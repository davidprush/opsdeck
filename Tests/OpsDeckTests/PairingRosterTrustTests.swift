
import Foundation
import Network
import Testing
@testable import OpsDeckCore
@testable import OpsDeckLink
@testable import OpsDeckNode

private func sendTrustRaw(_ message: OpsDeckWireMessage, port: UInt16) async throws {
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
    try await Task.sleep(for: .milliseconds(800))
}

@Suite("Pairing and roster trust", .serialized)
@MainActor
struct PairingRosterTrustTests {
    private func makeStateFolder() -> URL {
        URL(fileURLWithPath: "/tmp/od-\(UUID().uuidString.prefix(8))", isDirectory: true)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(condition())
    }

    @Test("Pairing with the right code cannot replace a linked Mac's stored identity with another key")
    func testPairingIdentityTakeover() async throws {
        let folders = [makeStateFolder(), makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let desk = FleetNodeController(stateDirectory: folders[0], preferredPort: 47991)
        let windowed = FleetNodeController(stateDirectory: folders[1], preferredPort: 47992)
        let newcomer = FleetNodeController(stateDirectory: folders[2], preferredPort: 47993)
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
        try await windowed.link(host: "127.0.0.1", port: 47991, code: desk.pairingCode, expectedFingerprint: nil)
        try await waitUntil { desk.nodes.contains { $0.id == windowedID } }
        for _ in 0..<2 { await desk.checkFleet() }
        let before = try #require(desk.nodes.first { $0.id == windowedID })
        #expect(before.cardKindLabel == nil)

        // A pairing client that knows the desk's code claims the linked peer's ID with its own key and says headless.
        let attacker = OpsDeckLinkService(identity: NodeIdentity(nodeID: windowedID), preferredPort: 47995)
        attacker.nodeKind = .headless
        _ = try? await attacker.pairWithPeer(host: "127.0.0.1", port: 47991, code: desk.pairingCode)
        try await Task.sleep(for: .seconds(1))
        for _ in 0..<2 { await desk.checkFleet() }
        let after = try #require(desk.nodes.first { $0.id == windowedID })
        #expect(after.tlsFingerprint == before.tlsFingerprint)
        #expect(after.publicKeyBase64 == before.publicKeyBase64)
        #expect(after.cardKindLabel == nil)
        #expect(desk.nodes.count == 2)

        // The linked Mac re-pairing with its own identity still works.
        try await windowed.link(host: "127.0.0.1", port: 47991, code: desk.pairingCode, expectedFingerprint: nil)
        #expect(desk.nodes.first { $0.id == windowedID }?.tlsFingerprint == before.tlsFingerprint)

        // A new Mac with the correct code is still added.
        try await newcomer.link(host: "127.0.0.1", port: 47991, code: desk.pairingCode, expectedFingerprint: nil)
        try await waitUntil { desk.nodes.contains { $0.id == newcomer.localNodeID } }
        #expect(desk.nodes.count == 3)
    }

    @Test("A roster sync or unenroll notice from a stranger does not add, change or remove any Mac")
    func testStrangerRosterAndUnenroll() async throws {
        let folders = [makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let desk = FleetNodeController(stateDirectory: folders[0], preferredPort: 47996)
        let windowed = FleetNodeController(stateDirectory: folders[1], preferredPort: 47997)
        let windowedID = windowed.localNodeID
        try desk.start(enableBonjour: false)
        try windowed.start(enableBonjour: false)
        defer {
            desk.stop()
            windowed.stop()
        }
        try await waitUntil { desk.isListening && windowed.isListening }
        try await windowed.link(host: "127.0.0.1", port: 47996, code: desk.pairingCode, expectedFingerprint: nil)
        try await waitUntil { desk.nodes.contains { $0.id == windowedID } }
        let count = desk.nodes.count

        let stranger = NodeIdentity()
        let ghost = RosterMemberEntry(nodeID: "ghost-mac", displayName: "Ghost", chipName: "M1", memoryTotalGB: 16,
                                      hostAddress: "127.0.0.1", port: 47998, linkType: .loopback,
                                      tlsFingerprint: stranger.tlsFingerprint, publicKeyBase64: stranger.publicKeyBase64)
        let ghostRoster = FleetRosterSnapshot(fleetEpoch: 50, members: [ghost])
        try await sendTrustRaw(OpsDeckWireMessage(kind: .rosterSync, nodeID: stranger.nodeID,
                                                  tlsFingerprint: stranger.tlsFingerprint, publicKeyBase64: stranger.publicKeyBase64,
                                                  signedRoster: try stranger.sign(ghostRoster)), port: 47996)
        try await Task.sleep(for: .seconds(1))
        #expect(!desk.nodes.contains { $0.id == "ghost-mac" })
        #expect(desk.nodes.count == count)

        // The stranger's own headless statement cannot label a Mac it did not get added.
        try await sendTrustRaw(OpsDeckWireMessage(kind: .statusRequest, nodeID: stranger.nodeID,
                                                  tlsFingerprint: stranger.tlsFingerprint, publicKeyBase64: stranger.publicKeyBase64,
                                                  signedStatus: try stranger.sign(NodeTelemetrySnapshot()),
                                                  signedNodeKind: try stranger.sign(NodeKindStatement(nodeKind: "headless"))), port: 47996)
        #expect(!desk.nodes.contains { $0.id == "ghost-mac" })

        // A stranger roster that lists the windowed peer as removed.
        let removal = FleetRosterSnapshot(fleetEpoch: 60, members: [], unenrolledIDs: [windowedID])
        try await sendTrustRaw(OpsDeckWireMessage(kind: .rosterSync, nodeID: stranger.nodeID,
                                                  tlsFingerprint: stranger.tlsFingerprint, publicKeyBase64: stranger.publicKeyBase64,
                                                  signedRoster: try stranger.sign(removal)), port: 47996)
        try await Task.sleep(for: .seconds(1))
        #expect(desk.nodes.contains { $0.id == windowedID })

        // A stranger roster that claims the linked peer's ID but is signed by the stranger.
        try await sendTrustRaw(OpsDeckWireMessage(kind: .rosterSync, nodeID: windowedID,
                                                  tlsFingerprint: stranger.tlsFingerprint, publicKeyBase64: stranger.publicKeyBase64,
                                                  signedRoster: try stranger.sign(removal)), port: 47996)
        try await Task.sleep(for: .seconds(1))
        #expect(desk.nodes.contains { $0.id == windowedID })

        // Unenroll notices naming the windowed peer: unsigned, and signed by the stranger.
        try await sendTrustRaw(OpsDeckWireMessage(kind: .unenrollNotice, nodeID: windowedID, reason: "Removed from fleet"), port: 47996)
        try await Task.sleep(for: .seconds(1))
        #expect(desk.nodes.contains { $0.id == windowedID })
        try await sendTrustRaw(OpsDeckWireMessage(kind: .unenrollNotice, nodeID: windowedID, tlsFingerprint: stranger.tlsFingerprint,
                                                  signedStatus: try stranger.sign(NodeTelemetrySnapshot())), port: 47996)
        try await Task.sleep(for: .seconds(1))
        #expect(desk.nodes.contains { $0.id == windowedID })
        #expect(desk.nodes.count == count)

        // The linked Mac itself can still unenroll: it removes the desk, and the desk drops it.
        windowed.removeNode(try #require(windowed.nodes.first { $0.id == desk.localNodeID }))
        try await waitUntil { !desk.nodes.contains { $0.id == windowedID } }
        #expect(!desk.nodes.contains { $0.id == windowedID })
    }
}
