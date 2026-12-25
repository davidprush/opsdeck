import Foundation
import Testing
@testable import OpsDeckCore
@testable import OpsDeckLink
@testable import OpsDeckNode
@testable import OpsDeckRoles

@Suite("Later rosters from a Mac that joined by pairing", .serialized)
@MainActor
struct LaterRosterTrustTests {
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

    /// A desk linked with a windowed Mac, which linked to the desk with the desk's code.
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

    /// A code holder pairs with the desk, carrying an empty roster, and stays up so it can send later rosters.
    private func joinLater(desk: FleetNodeController, port: UInt16) async throws -> OpsDeckLinkService {
        let joiner = OpsDeckLinkService(identity: NodeIdentity(), preferredPort: port)
        joiner.rosterProvider = { FleetRosterSnapshot(fleetEpoch: 1, members: []) }
        _ = try await joiner.pairWithPeer(host: "127.0.0.1", port: desk.listeningPort, code: desk.pairingCode)
        try await Task.sleep(for: .seconds(1))
        return joiner
    }

    private func sendLater(_ roster: FleetRosterSnapshot, from joiner: OpsDeckLinkService, to desk: FleetNodeController) async throws {
        let target = try #require(desk.nodes.first { $0.isLocal })
        try await joiner.syncRoster(roster, to: target)
        try await Task.sleep(for: .seconds(2))
    }

    @Test("After pairing, the joiner's later rosterSync cannot remove the windowed Mac that was already linked")
    func testLaterRosterCannotRemove() async throws {
        let folders = [makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let (desk, windowed) = try await linkedDeskAndWindowed(base: 48311, folders: folders)
        defer { desk.stop(); windowed.stop() }
        let wid = windowed.localNodeID
        let gk = NodeIdentity()
        let joiner = try await joinLater(desk: desk, port: 48315)
        #expect(desk.nodes.contains { $0.id == wid })
        let roster = FleetRosterSnapshot(fleetEpoch: 90, members: [entry("ghost-mac", "Ghost", port: 48316, gk)], unenrolledIDs: [wid])
        try await sendLater(roster, from: joiner, to: desk)
        #expect(desk.nodes.contains { $0.id == wid })
        #expect(!desk.unenrolledIDs.contains(wid))
        #expect(desk.fleetEpoch < 90)
    }

    @Test("The joiner's later roster cannot rename the windowed Mac that was already linked")
    func testLaterRosterCannotRename() async throws {
        let folders = [makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let (desk, windowed) = try await linkedDeskAndWindowed(base: 48321, folders: folders)
        defer { desk.stop(); windowed.stop() }
        let wid = windowed.localNodeID
        let before = try #require(desk.nodes.first { $0.id == wid })
        let joiner = try await joinLater(desk: desk, port: 48325)
        let renamed = entry(wid, "Moved", port: before.port, fingerprint: before.tlsFingerprint,
                            publicKey: before.publicKeyBase64, customLabel: "Moved")
        try await sendLater(FleetRosterSnapshot(fleetEpoch: 90, members: [renamed]), from: joiner, to: desk)
        let after = try #require(desk.nodes.first { $0.id == wid })
        #expect(after.displayName == before.displayName)
        #expect(after.customLabel == before.customLabel)
    }

    @Test("The joiner's later roster cannot restore a removed Mac that was linked when it joined")
    func testLaterRosterCannotRestore() async throws {
        let folders = [makeStateFolder(), makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let (desk, windowed) = try await linkedDeskAndWindowed(base: 48331, folders: folders)
        let third = FleetNodeController(stateDirectory: folders[2], preferredPort: 48333)
        defer { desk.stop(); windowed.stop(); third.stop() }
        try third.start(enableBonjour: false)
        try await waitUntil { third.isListening }
        try await third.link(host: "127.0.0.1", port: 48331, code: desk.pairingCode, expectedFingerprint: nil)
        let thirdID = third.localNodeID
        try await waitUntil { desk.nodes.contains { $0.id == thirdID } }
        let thirdNode = try #require(desk.nodes.first { $0.id == thirdID })
        // The joiner pairs while the third Mac is linked, so the third Mac is in its remembered set.
        let joiner = try await joinLater(desk: desk, port: 48335)
        third.stop()
        #expect(desk.removeNode(thirdNode))
        #expect(desk.unenrolledIDs.contains(thirdID))
        try await sendLater(FleetRosterSnapshot(fleetEpoch: 90, members: [RosterMemberEntry(node: thirdNode)]), from: joiner, to: desk)
        #expect(!desk.nodes.contains { $0.id == thirdID })
        #expect(desk.unenrolledIDs.contains(thirdID))
    }

    @Test("The joiner's later roster cannot change the roles held by a Mac that was already linked")
    func testLaterRosterCannotReplanRemembered() async throws {
        let folders = [makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let (desk, windowed) = try await linkedDeskAndWindowed(base: 48341, folders: folders)
        defer { desk.stop(); windowed.stop() }
        let wid = windowed.localNodeID
        desk.defineRole(name: "Kept", roleClass: .service)
        let kept = try #require(desk.rolePlan.roles.first { $0.name == "Kept" })
        desk.applyRoleAction(.assign(roleID: kept.id, toNodeID: wid))
        #expect(desk.rolePlan.roles(on: wid).map(\.id) == [kept.id])
        let joiner = try await joinLater(desk: desk, port: 48345)
        // The later roster drops the kept role from the windowed Mac and gives it an injected role.
        let injected = FleetRole(id: "role-injected", name: "Injected", roleClass: .service)
        let plan = RolePlanSnapshot(roles: [injected], assignments: [injected.id: [wid]])
        try await sendLater(FleetRosterSnapshot(fleetEpoch: 90, members: [], rolePlan: plan), from: joiner, to: desk)
        #expect(desk.rolePlan.roles(on: wid).map(\.id) == [kept.id])
        #expect(desk.rolePlan.roles.first { $0.id == kept.id }?.name == "Kept")
    }

    @Test("The joiner's later roster can still add a Mac it knows")
    func testLaterRosterCanAdd() async throws {
        let folders = [makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let (desk, windowed) = try await linkedDeskAndWindowed(base: 48351, folders: folders)
        defer { desk.stop(); windowed.stop() }
        let wid = windowed.localNodeID
        let joiner = try await joinLater(desk: desk, port: 48355)
        let known = NodeIdentity()
        try await sendLater(FleetRosterSnapshot(fleetEpoch: 90, members: [entry("known-mac", "Known", port: 48356, known)]),
                            from: joiner, to: desk)
        #expect(desk.nodes.contains { $0.id == "known-mac" })
        #expect(desk.nodes.contains { $0.id == wid })
    }

    @Test("An established linked Mac still propagates a removal of a Mac that joined later")
    func testEstablishedRemovalOfLaterJoiner() async throws {
        let folders = [makeStateFolder(), makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let (desk, windowed) = try await linkedDeskAndWindowed(base: 48361, folders: folders)
        let third = FleetNodeController(stateDirectory: folders[2], preferredPort: 48363)
        defer { desk.stop(); windowed.stop(); third.stop() }
        try third.start(enableBonjour: false)
        try await waitUntil { third.isListening }
        // The third Mac joins after the windowed Mac, so it is not in the desk's remembered set for the windowed Mac.
        try await third.link(host: "127.0.0.1", port: 48361, code: desk.pairingCode, expectedFingerprint: nil)
        let thirdID = third.localNodeID
        try await waitUntil { desk.nodes.contains { $0.id == thirdID } }
        for _ in 0..<3 { await windowed.checkFleet(); await desk.checkFleet() }
        try await waitUntil { windowed.nodes.contains { $0.id == thirdID } }
        #expect(windowed.nodes.contains { $0.id == thirdID })
        third.stop()
        #expect(desk.removeNode(try #require(desk.nodes.first { $0.id == thirdID })))
        for _ in 0..<8 where windowed.nodes.contains(where: { $0.id == thirdID }) {
            await windowed.checkFleet()
            try await Task.sleep(for: .milliseconds(500))
        }
        #expect(!windowed.nodes.contains { $0.id == thirdID })
        #expect(windowed.nodes.contains { $0.id == desk.localNodeID })
    }

    @Test("The remembered set survives a restart of the receiving Mac")
    func testRememberedSetSurvivesRestart() async throws {
        let folders = [makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        var (desk, windowed) = try await linkedDeskAndWindowed(base: 48371, folders: folders)
        defer { windowed.stop() }
        let wid = windowed.localNodeID
        let joiner = try await joinLater(desk: desk, port: 48375)
        desk.stop()
        try await Task.sleep(for: .seconds(1))
        desk = FleetNodeController(stateDirectory: folders[0], preferredPort: 48371)
        defer { desk.stop() }
        try desk.start(enableBonjour: false)
        try await waitUntil { desk.isListening }
        #expect(desk.nodes.contains { $0.id == wid })
        let gk = NodeIdentity()
        let roster = FleetRosterSnapshot(fleetEpoch: 90, members: [entry("ghost-mac", "Ghost", port: 48376, gk)], unenrolledIDs: [wid])
        try await sendLater(roster, from: joiner, to: desk)
        #expect(desk.nodes.contains { $0.id == wid })
        #expect(!desk.unenrolledIDs.contains(wid))
    }

    @Test("The Mac that starts the pairing also protects the Macs it already had linked")
    func testInitiatingSideProtectsItsLinkedMacs() async throws {
        let folders = [makeStateFolder(), makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        // The laptop links with the windowed Mac first.
        let laptop = FleetNodeController(stateDirectory: folders[0], preferredPort: 48381)
        let windowed = FleetNodeController(stateDirectory: folders[1], preferredPort: 48382)
        let desk = FleetNodeController(stateDirectory: folders[2], preferredPort: 48383)
        defer { laptop.stop(); windowed.stop(); desk.stop() }
        try laptop.start(enableBonjour: false)
        try windowed.start(enableBonjour: false)
        try desk.start(enableBonjour: false)
        try await waitUntil { laptop.isListening && windowed.isListening && desk.isListening }
        try await laptop.link(host: "127.0.0.1", port: 48382, code: windowed.pairingCode, expectedFingerprint: nil)
        let wid = windowed.localNodeID
        try await waitUntil { laptop.nodes.contains { $0.id == wid } }
        // Then the laptop starts a pairing with the desk.
        try await laptop.link(host: "127.0.0.1", port: 48383, code: desk.pairingCode, expectedFingerprint: nil)
        let deskID = desk.localNodeID
        try await waitUntil { laptop.nodes.contains { $0.id == deskID } }
        try await Task.sleep(for: .seconds(1))
        let target = try #require(laptop.nodes.first { $0.isLocal })
        let roster = FleetRosterSnapshot(fleetEpoch: 90, members: [], unenrolledIDs: [wid])
        let deskSender = OpsDeckLinkService(identity: desk.localIdentity, preferredPort: 48385)
        try await deskSender.syncRoster(roster, to: target)
        try await Task.sleep(for: .seconds(2))
        #expect(laptop.nodes.contains { $0.id == wid })
        #expect(!laptop.unenrolledIDs.contains(wid))
    }
}
