
import Foundation
import Network
import Testing
@testable import OpsDeckCore
@testable import OpsDeckLink
@testable import OpsDeckNode

/// Sends one length-framed wire message over plain TCP, the way any Mac on the network could.
private func sendRaw(_ message: OpsDeckWireMessage, port: UInt16) async throws {
    let conn = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: try! OpsDeckLinkService.rawTestClientTLSParameters())
    defer { conn.cancel() }
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
        conn.stateUpdateHandler = { state in
            if case .ready = state { cont.resume() }
            if case .failed(let e) = state { cont.resume(throwing: e) }
        }
        conn.start(queue: .global())
    }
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
    // Give the node time to answer and to apply the request.
    try await Task.sleep(for: .milliseconds(800))
}

@Suite("Incoming node kind is bound to the stored identity", .serialized)
@MainActor
struct IncomingKindBindingTests {
    private func makeStateFolder() -> URL {
        URL(fileURLWithPath: "/tmp/od-\(UUID().uuidString.prefix(8))", isDirectory: true)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(condition())
    }

    @Test("A status request signed by another identity cannot change a linked Mac's kind, verified mark or label")
    func testSpoofedIncomingKindIsRejected() async throws {
        let folders = [makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let desk = FleetNodeController(stateDirectory: folders[0], preferredPort: 47983)
        let windowed = FleetNodeController(stateDirectory: folders[1], preferredPort: 47984)
        let windowedID = windowed.localNodeID
        try desk.start(enableBonjour: false)
        try windowed.start(enableBonjour: false)
        defer {
            desk.stop()
            windowed.stop()
        }
        try await waitUntil { desk.isListening && windowed.isListening }
        try await desk.link(host: "127.0.0.1", port: 47984, code: windowed.pairingCode, expectedFingerprint: nil)
        for _ in 0..<3 {
            await desk.checkFleet()
            await windowed.checkFleet()
        }
        try await waitUntil { desk.nodes.first { $0.id == windowedID }?.kindVerified == true }
        let before = try #require(desk.nodes.first { $0.id == windowedID })
        #expect(before.runsHeadless == false)
        #expect(before.kindVerified == true)
        #expect(before.cardKindLabel == nil)

        // Another identity signs a status and a "headless" kind statement, both carrying the windowed peer's ID.
        let attacker = NodeIdentity(nodeID: windowedID)
        let spoof = OpsDeckWireMessage(
            kind: .statusRequest,
            nodeID: windowedID,
            tlsFingerprint: attacker.tlsFingerprint,
            publicKeyBase64: attacker.publicKeyBase64,
            signedStatus: try attacker.sign(NodeTelemetrySnapshot()),
            nodeKind: "headless",
            signedNodeKind: try attacker.sign(NodeKindStatement(nodeKind: "headless"))
        )
        try await sendRaw(spoof, port: 47983)
        try await Task.sleep(for: .seconds(1))

        let after = try #require(desk.nodes.first { $0.id == windowedID })
        #expect(after.runsHeadless == false)
        #expect(after.kindVerified == true)
        #expect(after.cardKindLabel == nil)

        // An unknown identity claiming an ID that is not linked creates no Mac and no kind.
        let stranger = NodeIdentity()
        let unknown = OpsDeckWireMessage(
            kind: .statusRequest,
            nodeID: stranger.nodeID,
            tlsFingerprint: stranger.tlsFingerprint,
            publicKeyBase64: stranger.publicKeyBase64,
            signedStatus: try stranger.sign(NodeTelemetrySnapshot()),
            signedNodeKind: try stranger.sign(NodeKindStatement(nodeKind: "headless"))
        )
        try await sendRaw(unknown, port: 47983)
        try await Task.sleep(for: .seconds(1))
        #expect(desk.nodes.count == 2)
        #expect(!desk.nodes.contains { $0.id == stranger.nodeID })

        // The real windowed peer can still confirm its own kind afterwards.
        await desk.checkFleet()
        let real = try #require(desk.nodes.first { $0.id == windowedID })
        #expect(real.runsHeadless == false)
        #expect(real.kindVerified == true)
    }
}
