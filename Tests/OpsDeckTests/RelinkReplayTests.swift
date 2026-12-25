
import Foundation
import Network
import Testing
@testable import OpsDeckCore
@testable import OpsDeckLink
@testable import OpsDeckNode

private final class RelinkConn: @unchecked Sendable {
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

private func fetchRosterForRelink(port: UInt16) async throws -> SignedStatusEnvelope<FleetRosterSnapshot>? {
    let c = RelinkConn(port: port)
    defer { c.conn.cancel() }
    try await c.open()
    try await c.send(OpsDeckWireMessage(kind: .statusRequest, nodeID: UUID().uuidString))
    return try await c.receive().signedRoster
}

/// Sends a relink request carrying a captured signed roster, with no pairing code, and returns the first reply kind.
private func replayRosterAsRelink(_ roster: SignedStatusEnvelope<FleetRosterSnapshot>, claimedID: String, port: UInt16) async throws -> OpsDeckWireMessage.Kind? {
    let c = RelinkConn(port: port)
    defer { c.conn.cancel() }
    try await c.open()
    try await c.send(OpsDeckWireMessage(kind: .relinkRequest, nodeID: claimedID, tlsFingerprint: roster.tlsFingerprint,
                                        publicKeyBase64: roster.signerPublicKeyBase64, signedRoster: roster))
    let reply = try? await c.receive()
    try await Task.sleep(for: .seconds(1))
    return reply?.kind
}

@Suite("Relink requests need a dedicated statement", .serialized)
@MainActor
struct RelinkReplayTests {
    private func makeStateFolder() -> URL {
        URL(fileURLWithPath: "/tmp/od-\(UUID().uuidString.prefix(8))", isDirectory: true)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<160 where !condition() {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    @Test("A captured signed roster replayed as a relink request does not restore a removed Mac, and a genuine undo still relinks")
    func testReplayedRosterRelinkRejected() async throws {
        let folders = [makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let desk = FleetNodeController(stateDirectory: folders[0], preferredPort: 49451)
        let windowed = FleetNodeController(stateDirectory: folders[1], preferredPort: 49452)
        let deskID = desk.localNodeID
        let windowedID = windowed.localNodeID
        try desk.start(enableBonjour: false)
        try windowed.start(enableBonjour: false)
        defer {
            desk.stop()
            windowed.stop()
        }
        try await waitUntil { desk.isListening && windowed.isListening }
        try await windowed.link(host: "127.0.0.1", port: 49451, code: desk.pairingCode, expectedFingerprint: nil)
        try await waitUntil { desk.nodes.contains { $0.id == windowedID } && windowed.nodes.contains { $0.id == deskID } }
        #expect(desk.nodes.count == 2)

        let rosterBefore = try windowed.localIdentity.sign(windowed.rosterSnapshot())

        // The windowed Mac removes the desk, so the desk drops the windowed Mac and remembers who removed it.
        windowed.removeNode(try #require(windowed.nodes.first { $0.id == deskID }))
        try await waitUntil { !desk.nodes.contains { $0.id == windowedID } }
        #expect(!desk.nodes.contains { $0.id == windowedID })
        #expect(desk.nodes.count == 1)

        let rosterAfter = try windowed.localIdentity.sign(windowed.rosterSnapshot())
        try await Task.sleep(for: .seconds(1))

        let replyAfter = try await replayRosterAsRelink(rosterAfter, claimedID: windowedID, port: 49451)
        #expect(replyAfter != .rosterAck)
        #expect(!desk.nodes.contains { $0.id == windowedID })
        #expect(desk.nodes.count == 1)

        let replyBefore = try await replayRosterAsRelink(rosterBefore, claimedID: windowedID, port: 49451)
        #expect(replyBefore != .rosterAck)
        try await Task.sleep(for: .seconds(1))
        #expect(!desk.nodes.contains { $0.id == windowedID })
        #expect(desk.nodes.count == 1)

        // A genuine undo by the Mac that removed the desk still links it again.
        windowed.undoLastChange()
        for _ in 0..<4 {
            await windowed.checkFleet()
            try await Task.sleep(for: .milliseconds(500))
        }
        try await waitUntil { desk.nodes.contains { $0.id == windowedID } }
        #expect(desk.nodes.contains { $0.id == windowedID })
        #expect(desk.nodes.count == 2)
    }
}
