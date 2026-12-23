
import Foundation
import Network
import Testing
@testable import OpsDeckCore
@testable import OpsDeckLink
@testable import OpsDeckNode

private final class BindConn: @unchecked Sendable {
    let conn: NWConnection
    init(port: UInt16) { conn = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: try! OpsDeckLinkService.rawTestClientTLSParameters()) }

    func open() async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            conn.stateUpdateHandler = { state in
                if case .ready = state { cont.resume() }
                if case .failed(let e) = state { cont.resume(throwing: e) }
            }
            conn.start(queue: .global())
        }
    }

    func send(_ message: OpsDeckWireMessage) async throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let body = try encoder.encode(message)
        var length = UInt32(body.count).bigEndian
        var framed = Data(bytes: &length, count: 4)
        framed.append(body)
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            conn.send(content: framed, completion: .contentProcessed { error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            })
        }
    }

    func receiveExact(_ count: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            conn.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                if let error { cont.resume(throwing: error) }
                else if let data, data.count == count { cont.resume(returning: data) }
                else { cont.resume(throwing: OpsDeckPairingError.connectionFailed("EOF")) }
            }
        }
    }

    func receive() async throws -> OpsDeckWireMessage {
        let header = try await receiveExact(4)
        let length = header.withUnsafeBytes { $0.load(as: UInt32.self).bigEndian }
        let body = try await receiveExact(Int(length))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(OpsDeckWireMessage.self, from: body)
    }
}

/// Fetches a signed status from a node with a plain status request under a random node ID.
private func fetchSignedStatus(port: UInt16) async throws -> SignedStatusEnvelope<NodeTelemetrySnapshot>? {
    let c = BindConn(port: port)
    defer { c.conn.cancel() }
    try await c.open()
    try await c.send(OpsDeckWireMessage(kind: .statusRequest, nodeID: UUID().uuidString))
    return try await c.receive().signedStatus
}

/// Pairs claiming an identity, sending a captured signed status and the given binding signature.
private func pairReplaying(port: UInt16, code: String, claimedID: String, fingerprint: String, publicKey: String,
                           captured: SignedStatusEnvelope<NodeTelemetrySnapshot>?,
                           name: String, listenPort: UInt16) async throws -> (OpsDeckWireMessage.Kind?, String) {
    let c = BindConn(port: port)
    defer { c.conn.cancel() }
    try await c.open()
    try await c.send(OpsDeckWireMessage(kind: .pairHello, nodeID: claimedID, displayName: name,
                                        tlsFingerprint: fingerprint, publicKeyBase64: publicKey, listeningPort: listenPort))
    let challenge = try await c.receive()
    guard challenge.kind == .pairChallenge, let nonce = challenge.nonce else { return (challenge.kind, "") }
    let proof = PairingCodeAuth.computeProof(code: code, nonce: nonce, clientFingerprint: fingerprint,
                                             serverFingerprint: challenge.tlsFingerprint)
    try await c.send(OpsDeckWireMessage(kind: .pairVerify, nodeID: claimedID, displayName: name,
                                        tlsFingerprint: fingerprint, publicKeyBase64: publicKey, listeningPort: listenPort,
                                        nonce: nonce, proof: proof, signedStatus: captured, nodeKind: "windowed"))
    let reply = try? await c.receive()
    return (reply?.kind, nonce)
}

@Suite("Pairing proof is bound to the exchange", .serialized)
@MainActor
struct PairingReplayTests {
    private func makeStateFolder() -> URL {
        URL(fileURLWithPath: "/tmp/od-\(UUID().uuidString.prefix(8))", isDirectory: true)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(condition())
    }

    private func snapshot(_ n: FleetNode) -> [String] {
        [n.tlsFingerprint, n.publicKeyBase64, "\(n.port)", n.displayName, n.customLabel ?? "", n.cardKindLabel ?? "", "\(n.kindVerified ?? false)"]
    }

    @Test("A replayed signed status cannot pair as a linked Mac, and genuine pairing and re-pair still work")
    func testReplayedSignedStatusRejected() async throws {
        let folders = [makeStateFolder(), makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let desk = FleetNodeController(stateDirectory: folders[0], preferredPort: 49311)
        let windowed = FleetNodeController(stateDirectory: folders[1], preferredPort: 49312)
        let newcomer = FleetNodeController(stateDirectory: folders[2], preferredPort: 49313)
        let windowedID = windowed.localNodeID
        try desk.start(enableBonjour: false)
        try windowed.start(enableBonjour: false)
        try newcomer.start(enableBonjour: false)
        defer {
            desk.stop()
            windowed.stop()
            newcomer.stop()
        }
        try await waitUntil { desk.isListening && windowed.isListening && newcomer.isListening }
        try await windowed.link(host: "127.0.0.1", port: 49311, code: desk.pairingCode, expectedFingerprint: nil)
        try await waitUntil { desk.nodes.contains { $0.id == windowedID } }
        for _ in 0..<2 { await desk.checkFleet() }
        let before = try #require(desk.nodes.first { $0.id == windowedID })
        let epochBefore = desk.fleetEpoch

        let captured = try #require(try await fetchSignedStatus(port: 49312))
        #expect(captured.verify(expectedFingerprint: before.tlsFingerprint))

        // Replay with no binding signature.
        let r1 = try await pairReplaying(port: 49311, code: desk.pairingCode, claimedID: windowedID, fingerprint: before.tlsFingerprint,
                                         publicKey: before.publicKeyBase64, captured: captured, name: "RawPair", listenPort: 49332)
        #expect(r1.0 != .pairAccepted)
        try await Task.sleep(for: .seconds(1))
        let after = try #require(desk.nodes.first { $0.id == windowedID })
        #expect(snapshot(after) == snapshot(before))
        #expect(desk.fleetEpoch == epochBefore)
        #expect(desk.nodes.count == 2)

        // Genuine pairing of a new Mac and a genuine re-pair by the real peer still succeed.
        try await newcomer.link(host: "127.0.0.1", port: 49311, code: desk.pairingCode, expectedFingerprint: nil)
        try await waitUntil { desk.nodes.contains { $0.id == newcomer.localNodeID } }
        try await windowed.link(host: "127.0.0.1", port: 49311, code: desk.pairingCode, expectedFingerprint: nil)
        let restored = try #require(desk.nodes.first { $0.id == windowedID })
        #expect(snapshot(restored) == snapshot(before))
        #expect(desk.nodes.count == 3)
    }
}
