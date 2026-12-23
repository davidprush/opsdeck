
import Foundation
import Testing
@testable import OpsDeckCore
@testable import OpsDeckLink
@testable import OpsDeckNode
@testable import OpsDeckRoles

@Suite("Roster trust for newly joined Macs", .serialized)
@MainActor
struct JoinedRosterTrustTests {
    private func makeStateFolder() -> URL {
        URL(fileURLWithPath: "/tmp/od-\(UUID().uuidString.prefix(8))", isDirectory: true)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(condition())
    }

    private func entry(_ id: String, _ name: String, port: UInt16, _ identity: NodeIdentity) -> RosterMemberEntry {
        RosterMemberEntry(nodeID: id, displayName: name, chipName: "M1", memoryTotalGB: 16,
                          hostAddress: "127.0.0.1", port: port, linkType: .loopback,
                          tlsFingerprint: identity.tlsFingerprint, publicKeyBase64: identity.publicKeyBase64)
    }

    /// A desk linked with a windowed Mac. The windowed Mac is stopped afterwards only when asked.
    private func linkedDeskAndWindowed(base: UInt16, folders: [URL]) async throws -> (FleetNodeController, FleetNodeController) {
        let desk = FleetNodeController(stateDirectory: folders[0], preferredPort: base)
        let windowed = FleetNodeController(stateDirectory: folders[1], preferredPort: base + 1)
        try desk.start(enableBonjour: false)
        try windowed.start(enableBonjour: false)
        try await waitUntil { desk.isListening && windowed.isListening }
        try await windowed.link(host: "127.0.0.1", port: base, code: desk.pairingCode, expectedFingerprint: nil)
        let windowedID = windowed.localNodeID
        try await waitUntil { desk.nodes.contains { $0.id == windowedID } }
        return (desk, windowed)
    }

    /// A newly joined code holder pairs with the desk and sends the given roster inside the pairing.
    private func join(desk: FleetNodeController, port: UInt16, roster: FleetRosterSnapshot) async throws -> OpsDeckLinkService {
        let joiner = OpsDeckLinkService(identity: NodeIdentity(), preferredPort: port)
        joiner.rosterProvider = { roster }
        _ = try await joiner.pairWithPeer(host: "127.0.0.1", port: desk.listeningPort, code: desk.pairingCode)
        try await Task.sleep(for: .seconds(1))
        return joiner
    }

    @Test("A newly joined code holder's pairing roster cannot remove an already linked Mac, and the linked Mac stays")
    func testJoinedRosterCannotRemove() async throws {
        let folders = [makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let (desk, windowed) = try await linkedDeskAndWindowed(base: 48111, folders: folders)
        defer { desk.stop(); windowed.stop() }
        let windowedID = windowed.localNodeID
        let epochBefore = desk.fleetEpoch
        let ghostKey = NodeIdentity()
        let roster = FleetRosterSnapshot(fleetEpoch: 90,
                                         members: [entry("ghost-mac", "Ghost", port: 48124, ghostKey)],
                                         unenrolledIDs: [windowedID])
        _ = try await join(desk: desk, port: 48125, roster: roster)
        #expect(desk.nodes.contains { $0.id == windowedID })
        #expect(!desk.unenrolledIDs.contains(windowedID))
        #expect(desk.fleetEpoch < 90)
        #expect(desk.fleetEpoch >= epochBefore)
        // Later checks carry the joiner's roster again; the linked Mac still stays.
        for _ in 0..<2 { await desk.checkFleet() }
        try await Task.sleep(for: .seconds(1))
        #expect(desk.nodes.contains { $0.id == windowedID })
    }

    @Test("A newly joined code holder's pairing roster cannot rename an already linked Mac or change the role plan")
    func testJoinedRosterCannotRenameOrReplan() async throws {
        let folders = [makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let (desk, windowed) = try await linkedDeskAndWindowed(base: 48131, folders: folders)
        defer { desk.stop(); windowed.stop() }
        let windowedID = windowed.localNodeID
        let before = try #require(desk.nodes.first { $0.id == windowedID })
        let planBefore = desk.rolePlan
        let moved = RosterMemberEntry(nodeID: windowedID, displayName: "Moved", customLabel: "Moved", chipName: "M1",
                                      memoryTotalGB: 16, hostAddress: "127.0.0.1", port: base(windowed), linkType: .loopback,
                                      tlsFingerprint: before.tlsFingerprint, publicKeyBase64: before.publicKeyBase64)
        let plan = RolePlanSnapshot(roles: [FleetRole(id: "role-x", name: "Injected", roleClass: .service)], assignments: [:])
        _ = try await join(desk: desk, port: 48135, roster: FleetRosterSnapshot(fleetEpoch: 90, members: [moved], rolePlan: plan))
        let after = try #require(desk.nodes.first { $0.id == windowedID })
        #expect(after.displayName == before.displayName)
        #expect(after.customLabel == before.customLabel)
        #expect(desk.rolePlan == planBefore)
    }

    private func base(_ c: FleetNodeController) -> UInt16 { c.listeningPort }

    @Test("A newly joined code holder's pairing roster can still add a Mac it knows")
    func testJoinedRosterInheritedAddition() async throws {
        let folders = [makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let (desk, windowed) = try await linkedDeskAndWindowed(base: 48141, folders: folders)
        defer { desk.stop(); windowed.stop() }
        let windowedID = windowed.localNodeID
        let known = NodeIdentity()
        let roster = FleetRosterSnapshot(fleetEpoch: 90, members: [entry("known-mac", "Known", port: 48154, known)])
        _ = try await join(desk: desk, port: 48155, roster: roster)
        try await waitUntil { desk.nodes.contains { $0.id == "known-mac" } }
        #expect(desk.nodes.contains { $0.id == "known-mac" })
        #expect(desk.nodes.contains { $0.id == windowedID })
    }

    @Test("A newly joined Mac's pairing roster cannot restore a Mac this fleet removed")
    func testJoinedRosterCannotRestore() async throws {
        let folders = [makeStateFolder(), makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let (desk, windowed) = try await linkedDeskAndWindowed(base: 48161, folders: folders)
        let third = FleetNodeController(stateDirectory: folders[2], preferredPort: 48163)
        defer { desk.stop(); windowed.stop(); third.stop() }
        try third.start(enableBonjour: false)
        try await waitUntil { third.isListening }
        try await third.link(host: "127.0.0.1", port: 48161, code: desk.pairingCode, expectedFingerprint: nil)
        let thirdID = third.localNodeID
        try await waitUntil { desk.nodes.contains { $0.id == thirdID } }
        let thirdNode = try #require(desk.nodes.first { $0.id == thirdID })
        #expect(desk.removeNode(thirdNode))
        #expect(desk.unenrolledIDs.contains(thirdID))
        third.stop()
        let roster = FleetRosterSnapshot(fleetEpoch: 90, members: [RosterMemberEntry(node: thirdNode)])
        _ = try await join(desk: desk, port: 48165, roster: roster)
        #expect(!desk.nodes.contains { $0.id == thirdID })
        #expect(desk.unenrolledIDs.contains(thirdID))
    }

    @Test("An established linked Mac still propagates a removal through its roster")
    func testEstablishedRosterPropagatesRemoval() async throws {
        let folders = [makeStateFolder(), makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let (desk, windowed) = try await linkedDeskAndWindowed(base: 48171, folders: folders)
        let third = FleetNodeController(stateDirectory: folders[2], preferredPort: 48173)
        defer { desk.stop(); windowed.stop(); third.stop() }
        try third.start(enableBonjour: false)
        try await waitUntil { third.isListening }
        try await third.link(host: "127.0.0.1", port: 48171, code: desk.pairingCode, expectedFingerprint: nil)
        let thirdID = third.localNodeID
        let windowedID = windowed.localNodeID
        try await waitUntil { desk.nodes.contains { $0.id == thirdID } }
        // The windowed Mac learns the third Mac from the desk, an established member.
        for _ in 0..<3 { await windowed.checkFleet(); await desk.checkFleet() }
        try await waitUntil { windowed.nodes.contains { $0.id == thirdID } }
        #expect(windowed.nodes.contains { $0.id == thirdID })

        // The desk, linked before, removes the third Mac. The windowed Mac takes that removal from the desk's roster.
        #expect(desk.removeNode(try #require(desk.nodes.first { $0.id == thirdID })))
        for _ in 0..<6 where windowed.nodes.contains(where: { $0.id == thirdID }) {
            await windowed.checkFleet()
            try await Task.sleep(for: .milliseconds(500))
        }
        #expect(!windowed.nodes.contains { $0.id == thirdID })
        #expect(windowed.nodes.contains { $0.id == desk.localNodeID })
        #expect(desk.nodes.contains { $0.id == windowedID })
    }
}
