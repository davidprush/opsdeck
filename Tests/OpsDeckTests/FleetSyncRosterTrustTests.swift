import Foundation
import Testing
@testable import OpsDeckCore
@testable import OpsDeckLink
@testable import OpsDeckNode
@testable import OpsDeckRoles

@Suite("Later rosters from a Mac first learned through fleet sync", .serialized)
@MainActor
struct FleetSyncRosterTrustTests {
    private func makeStateFolder() -> URL {
        URL(fileURLWithPath: "/tmp/od-\(UUID().uuidString.prefix(8))", isDirectory: true)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(condition())
    }

    private func entry(_ id: String, _ name: String, port: UInt16, fingerprint: String, publicKey: String,
                       customLabel: String? = nil) -> RosterMemberEntry {
        RosterMemberEntry(nodeID: id, displayName: name, customLabel: customLabel, chipName: "M1", memoryTotalGB: 16,
                          hostAddress: "127.0.0.1", port: port, linkType: .loopback,
                          tlsFingerprint: fingerprint, publicKeyBase64: publicKey)
    }

    private func entry(_ id: String, _ name: String, port: UInt16, _ identity: NodeIdentity) -> RosterMemberEntry {
        entry(id, name, port: port, fingerprint: identity.tlsFingerprint, publicKey: identity.publicKeyBase64)
    }

    private func start(_ c: FleetNodeController) async throws {
        try c.start(enableBonjour: false)
        try await waitUntil { c.isListening }
    }

    /// Desk linked with the windowed Mac. Then the newcomer links with the windowed Mac, and the desk learns the
    /// newcomer only through fleet sync from the windowed Mac.
    private func deskLearnsNewcomerThroughSync(base: UInt16, folders: [URL]) async throws -> (FleetNodeController, FleetNodeController, FleetNodeController) {
        let desk = FleetNodeController(stateDirectory: folders[0], preferredPort: base)
        let windowed = FleetNodeController(stateDirectory: folders[1], preferredPort: base + 1)
        let newcomer = FleetNodeController(stateDirectory: folders[2], preferredPort: base + 2)
        try await start(desk)
        try await start(windowed)
        try await start(newcomer)
        try await windowed.link(host: "127.0.0.1", port: base, code: desk.pairingCode, expectedFingerprint: nil)
        let windowedID = windowed.localNodeID
        try await waitUntil { desk.nodes.contains { $0.id == windowedID } }
        try await newcomer.link(host: "127.0.0.1", port: base + 1, code: windowed.pairingCode, expectedFingerprint: nil)
        let newcomerID = newcomer.localNodeID
        try await waitUntil { windowed.nodes.contains { $0.id == newcomerID } }
        for _ in 0..<12 where !desk.nodes.contains(where: { $0.id == newcomerID }) {
            await windowed.checkFleet()
            await desk.checkFleet()
            try await Task.sleep(for: .milliseconds(300))
        }
        #expect(desk.nodes.contains { $0.id == newcomerID })
        return (desk, windowed, newcomer)
    }

    /// The newcomer, using its own identity, sends a later roster straight to the desk.
    private func sendLater(_ roster: FleetRosterSnapshot, from newcomer: FleetNodeController, port: UInt16, to desk: FleetNodeController) async throws {
        let sender = OpsDeckLinkService(identity: newcomer.localIdentity, preferredPort: port)
        let target = try #require(desk.nodes.first { $0.isLocal })
        try await sender.syncRoster(roster, to: target)
        try await Task.sleep(for: .seconds(2))
    }

    @Test("A Mac first learned through fleet sync cannot later remove a Mac that was already linked when it was learned")
    func testSyncedMacCannotRemove() async throws {
        let folders = (0..<3).map { _ in makeStateFolder() }
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let (desk, windowed, newcomer) = try await deskLearnsNewcomerThroughSync(base: 48411, folders: folders)
        defer { desk.stop(); windowed.stop(); newcomer.stop() }
        let wid = windowed.localNodeID
        let gk = NodeIdentity()
        let roster = FleetRosterSnapshot(fleetEpoch: 90, members: [entry("ghost-mac", "Ghost", port: 48416, gk)], unenrolledIDs: [wid])
        try await sendLater(roster, from: newcomer, port: 48415, to: desk)
        #expect(desk.nodes.contains { $0.id == wid })
        #expect(!desk.unenrolledIDs.contains(wid))
        #expect(desk.fleetEpoch < 90)
    }

    @Test("A Mac first learned through fleet sync cannot later rename a Mac that was already linked when it was learned")
    func testSyncedMacCannotRename() async throws {
        let folders = (0..<3).map { _ in makeStateFolder() }
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let (desk, windowed, newcomer) = try await deskLearnsNewcomerThroughSync(base: 48421, folders: folders)
        defer { desk.stop(); windowed.stop(); newcomer.stop() }
        let wid = windowed.localNodeID
        let before = try #require(desk.nodes.first { $0.id == wid })
        let renamed = entry(wid, "Moved", port: before.port, fingerprint: before.tlsFingerprint,
                            publicKey: before.publicKeyBase64, customLabel: "Moved")
        try await sendLater(FleetRosterSnapshot(fleetEpoch: 90, members: [renamed]), from: newcomer, port: 48425, to: desk)
        let after = try #require(desk.nodes.first { $0.id == wid })
        #expect(after.displayName == before.displayName)
        #expect(after.customLabel == before.customLabel)
    }

    @Test("A Mac first learned through fleet sync cannot later restore a removed Mac that was linked when it was learned")
    func testSyncedMacCannotRestore() async throws {
        let folders = (0..<3).map { _ in makeStateFolder() }
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let (desk, windowed, newcomer) = try await deskLearnsNewcomerThroughSync(base: 48431, folders: folders)
        defer { desk.stop(); windowed.stop(); newcomer.stop() }
        let wid = windowed.localNodeID
        let windowedNode = try #require(desk.nodes.first { $0.id == wid })
        windowed.stop()
        #expect(desk.removeNode(windowedNode))
        #expect(desk.unenrolledIDs.contains(wid))
        try await sendLater(FleetRosterSnapshot(fleetEpoch: 90, members: [RosterMemberEntry(node: windowedNode)]), from: newcomer, port: 48435, to: desk)
        #expect(!desk.nodes.contains { $0.id == wid })
        #expect(desk.unenrolledIDs.contains(wid))
    }

    @Test("A Mac first learned through fleet sync cannot later change the roles held by a Mac that was already linked")
    func testSyncedMacCannotReplan() async throws {
        let folders = (0..<3).map { _ in makeStateFolder() }
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let (desk, windowed, newcomer) = try await deskLearnsNewcomerThroughSync(base: 48441, folders: folders)
        defer { desk.stop(); windowed.stop(); newcomer.stop() }
        let wid = windowed.localNodeID
        desk.defineRole(name: "Kept", roleClass: .service)
        let kept = try #require(desk.rolePlan.roles.first { $0.name == "Kept" })
        desk.applyRoleAction(.assign(roleID: kept.id, toNodeID: wid))
        #expect(desk.rolePlan.roles(on: wid).map(\.id) == [kept.id])
        let injected = FleetRole(id: "role-injected", name: "Injected", roleClass: .service)
        let plan = RolePlanSnapshot(roles: [injected], assignments: [injected.id: [wid]])
        try await sendLater(FleetRosterSnapshot(fleetEpoch: 90, members: [], rolePlan: plan), from: newcomer, port: 48445, to: desk)
        #expect(desk.rolePlan.roles(on: wid).map(\.id) == [kept.id])
        #expect(desk.rolePlan.roles.first { $0.id == kept.id }?.name == "Kept")
    }

    @Test("A Mac first learned through fleet sync can still add a Mac it knows")
    func testSyncedMacCanAdd() async throws {
        let folders = (0..<3).map { _ in makeStateFolder() }
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let (desk, windowed, newcomer) = try await deskLearnsNewcomerThroughSync(base: 48451, folders: folders)
        defer { desk.stop(); windowed.stop(); newcomer.stop() }
        let wid = windowed.localNodeID
        let known = NodeIdentity()
        try await sendLater(FleetRosterSnapshot(fleetEpoch: 90, members: [entry("known-mac", "Known", port: 48456, known)]),
                            from: newcomer, port: 48455, to: desk)
        #expect(desk.nodes.contains { $0.id == "known-mac" })
        #expect(desk.nodes.contains { $0.id == wid })
    }

    @Test("An established linked Mac still propagates a removal of a Mac that was learned later through fleet sync")
    func testEstablishedRemovalOfSyncedMac() async throws {
        let folders = (0..<3).map { _ in makeStateFolder() }
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let (desk, windowed, newcomer) = try await deskLearnsNewcomerThroughSync(base: 48461, folders: folders)
        defer { desk.stop(); windowed.stop(); newcomer.stop() }
        let nid = newcomer.localNodeID
        // The windowed Mac was linked with the desk before the newcomer appeared, so the newcomer is not in
        // the desk's remembered set for the windowed Mac.
        newcomer.stop()
        #expect(windowed.removeNode(try #require(windowed.nodes.first { $0.id == nid })))
        for _ in 0..<10 where desk.nodes.contains(where: { $0.id == nid }) {
            await desk.checkFleet()
            await windowed.checkFleet()
            try await Task.sleep(for: .milliseconds(500))
        }
        #expect(!desk.nodes.contains { $0.id == nid })
        #expect(desk.nodes.contains { $0.id == windowed.localNodeID })
    }

    @Test("The remembered set for a Mac learned through fleet sync survives a restart of the receiving Mac")
    func testSyncedRememberedSetSurvivesRestart() async throws {
        let folders = (0..<3).map { _ in makeStateFolder() }
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        var (desk, windowed, newcomer) = try await deskLearnsNewcomerThroughSync(base: 48471, folders: folders)
        defer { windowed.stop(); newcomer.stop() }
        let wid = windowed.localNodeID
        desk.stop()
        try await Task.sleep(for: .seconds(1))
        desk = FleetNodeController(stateDirectory: folders[0], preferredPort: 48471)
        defer { desk.stop() }
        try await start(desk)
        #expect(desk.nodes.contains { $0.id == wid })
        let gk = NodeIdentity()
        let roster = FleetRosterSnapshot(fleetEpoch: 90, members: [entry("ghost-mac", "Ghost", port: 48476, gk)], unenrolledIDs: [wid])
        try await sendLater(roster, from: newcomer, port: 48475, to: desk)
        #expect(desk.nodes.contains { $0.id == wid })
        #expect(!desk.unenrolledIDs.contains(wid))
    }
}
