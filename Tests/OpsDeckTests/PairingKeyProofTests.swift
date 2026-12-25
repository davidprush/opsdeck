
import Foundation
import Network
import Testing
@testable import OpsDeckCore
@testable import OpsDeckLink
@testable import OpsDeckNode

private final class ProofConn: @unchecked Sendable {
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

/// Pairs as a client that knows the code, the claimed ID and the claimed fingerprint, but holds no key and sends no signatures.
private func pairWithoutSignature(port: UInt16, code: String, claimedID: String, claimedFingerprint: String,
                                  publicKey: String, name: String, listenPort: UInt16) async throws -> OpsDeckWireMessage.Kind? {
    let c = ProofConn(port: port)
    defer { c.conn.cancel() }
    try await c.open()
    try await c.send(OpsDeckWireMessage(kind: .pairHello, nodeID: claimedID, displayName: name,
                                        tlsFingerprint: claimedFingerprint, publicKeyBase64: publicKey, listeningPort: listenPort))
    let challenge = try await c.receive()
    guard challenge.kind == .pairChallenge, let nonce = challenge.nonce else { return challenge.kind }
    let proof = PairingCodeAuth.computeProof(code: code, nonce: nonce, clientFingerprint: claimedFingerprint,
                                             serverFingerprint: challenge.tlsFingerprint)
    try await c.send(OpsDeckWireMessage(kind: .pairVerify, nodeID: claimedID, displayName: name,
                                        tlsFingerprint: claimedFingerprint, publicKeyBase64: publicKey, listeningPort: listenPort,
                                        nonce: nonce, proof: proof, nodeKind: "headless"))
    return try? await c.receive().kind
}

@Suite("Pairing proves possession of the identity key", .serialized)
@MainActor
struct PairingKeyProofTests {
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
        [n.tlsFingerprint, n.publicKeyBase64, "\(n.port)", n.displayName, n.customLabel ?? "", n.cardKindLabel ?? "", "\(n.kindVerified ?? false)", "\(n.runsHeadless ?? false)"]
    }

    @Test("Pairing that claims a linked Mac's ID and fingerprint without a signature changes nothing, with an empty or stored public key")
    func testNoSignaturePairingChangesNothing() async throws {
        let folders = [makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let desk = FleetNodeController(stateDirectory: folders[0], preferredPort: 48511)
        let windowed = FleetNodeController(stateDirectory: folders[1], preferredPort: 48512)
        let windowedID = windowed.localNodeID
        try desk.start(enableBonjour: false)
        try windowed.start(enableBonjour: false)
        defer {
            desk.stop()
            windowed.stop()
        }
        try await waitUntil { desk.isListening && windowed.isListening }
        try await windowed.link(host: "127.0.0.1", port: 48511, code: desk.pairingCode, expectedFingerprint: nil)
        try await waitUntil { desk.nodes.contains { $0.id == windowedID } }
        for _ in 0..<2 { await desk.checkFleet() }
        let before = try #require(desk.nodes.first { $0.id == windowedID })
        #expect(!before.publicKeyBase64.isEmpty)

        // Empty public key case.
        let r1 = try await pairWithoutSignature(port: 48511, code: desk.pairingCode, claimedID: windowedID,
                                                claimedFingerprint: before.tlsFingerprint, publicKey: "", name: "RawPair", listenPort: 48522)
        #expect(r1 != .pairAccepted)
        try await Task.sleep(for: .seconds(1))
        var after = try #require(desk.nodes.first { $0.id == windowedID })
        #expect(snapshot(after) == snapshot(before))
        #expect(after.publicKeyBase64 == before.publicKeyBase64)

        // Stored public key case.
        let r2 = try await pairWithoutSignature(port: 48511, code: desk.pairingCode, claimedID: windowedID,
                                                claimedFingerprint: before.tlsFingerprint, publicKey: before.publicKeyBase64,
                                                name: "RawPair", listenPort: 48523)
        #expect(r2 != .pairAccepted)
        try await Task.sleep(for: .seconds(1))
        after = try #require(desk.nodes.first { $0.id == windowedID })
        #expect(snapshot(after) == snapshot(before))

        // A new Mac ID with no signature is not added either.
        let stranger = NodeIdentity()
        let r3 = try await pairWithoutSignature(port: 48511, code: desk.pairingCode, claimedID: stranger.nodeID,
                                                claimedFingerprint: stranger.tlsFingerprint, publicKey: stranger.publicKeyBase64,
                                                name: "NoSig", listenPort: 48524)
        #expect(r3 != .pairAccepted)
        try await Task.sleep(for: .seconds(1))
        #expect(desk.nodes.count == 2)

        // The real peer can still re-pair.
        try await windowed.link(host: "127.0.0.1", port: 48511, code: desk.pairingCode, expectedFingerprint: nil)
        #expect(desk.nodes.first { $0.id == windowedID }?.tlsFingerprint == before.tlsFingerprint)
        #expect(desk.nodes.count == 2)
    }
}
