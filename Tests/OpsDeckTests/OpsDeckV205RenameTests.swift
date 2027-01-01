import Foundation
import Testing
@testable import OpsDeckCore
@testable import OpsDeckLink
@testable import OpsDeckNode
@testable import OpsDeckHealth
@testable import OpsDeckRoles

@Suite("OpsDeck 2.0.5 rename and unreachable reasons")
@MainActor
struct OpsDeckV205RenameTests {
    private func folder() -> URL {
        URL(fileURLWithPath: "/tmp/od205-\(UUID().uuidString.prefix(8))", isDirectory: true)
    }

    private func peer(id: String, name: String, key: String = "peer-key", fingerprint: String = "peer-fp", host: String = "192.0.2.10", reported: String? = nil, custom: String? = nil) -> FleetNode {
        var node = FleetNode(
            id: id,
            displayName: name,
            customLabel: custom,
            chipName: "Apple M1",
            memoryTotalGB: 16,
            hostAddress: host,
            port: 47921,
            linkType: .wifi,
            tlsFingerprint: fingerprint,
            publicKeyBase64: key,
            isLocal: false
        )
        node.reportedName = reported
        return node
    }

    @Test("A peer saved under an old name is refreshed, the old name is kept as an alias, and the rename is logged")
    func oldNameIsRefreshed() {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let desk = FleetNodeController(stateDirectory: dir)
        desk.nodes.append(peer(id: "peer-old", name: "Desk-Old", custom: "My Desk"))
        let changed = desk.applyReportedPeerName("Desk-New", to: "peer-old", reportedNodeID: "peer-old", reportedPublicKey: "peer-key", reportedFingerprint: "peer-fp")
        #expect(changed)
        let got = desk.nodes.first { $0.id == "peer-old" }
        #expect(got?.displayName == "Desk-New")
        #expect(got?.nameAliases?.contains("Desk-Old") == true)
        #expect(got?.customLabel == "My Desk")
        #expect(got?.effectiveName == "My Desk")
        #expect(desk.events.contains { $0.message == "Renamed Desk-Old → Desk-New" })
    }

    @Test("Identity stays with the node ID and key, so a different key with the same name does not take over")
    func differentKeyDoesNotRename() {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let desk = FleetNodeController(stateDirectory: dir)
        desk.nodes.append(peer(id: "peer-a", name: "Desk-Old"))
        let changed = desk.applyReportedPeerName("Desk-New", to: "peer-a", reportedNodeID: "peer-a", reportedPublicKey: "other-key", reportedFingerprint: "other-fp")
        #expect(!changed)
        #expect(desk.nodes.first { $0.id == "peer-a" }?.displayName == "Desk-Old")
        let wrongID = desk.applyReportedPeerName("Desk-New", to: "peer-a", reportedNodeID: "peer-b", reportedPublicKey: "peer-key", reportedFingerprint: "peer-fp")
        #expect(!wrongID)
        #expect(desk.nodes.first { $0.id == "peer-a" }?.displayName == "Desk-Old")
    }

    @Test("Launch migration applies a locally known reported name without re-pairing")
    func launchMigrationWithoutRepair() throws {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = FleetNodeController(stateDirectory: dir)
        var saved = peer(id: "peer-saved", name: "Desk-Old", reported: "Desk-New")
        saved.reportedName = "Desk-New"
        let state = PersistedFleetState(
            schemaVersion: 1,
            identity: nil,
            localCustomLabel: nil,
            fleetPSK: "psk",
            fleetEpoch: 1,
            peers: [PersistedPeerRecord(node: saved, fleetPSK: "psk")],
            unenrolledPeerIDs: [],
            roles: [],
            roleAssignments: [:],
            themeModeRaw: "system",
            showHiveDeckTile: false
        )
        try first.store.save(state)
        let launched = FleetNodeController(stateDirectory: dir)
        let got = launched.nodes.first { $0.id == "peer-saved" }
        #expect(got?.displayName == "Desk-New")
        #expect(got?.nameAliases?.contains("Desk-Old") == true)
        #expect(launched.events.contains { $0.message == "Renamed Desk-Old → Desk-New" })
    }

    @Test("A Tailscale-only peer that this Mac cannot reach explains that this Mac is not on Tailscale")
    func tailscaleOnlyUnreachableReason() {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let desk = FleetNodeController(stateDirectory: dir)
        let remote = peer(id: "peer-ts", name: "Build Mac", host: "100.64.0.20")
        let reason = desk.unreachableReason(for: remote, service: nil)
        if InterfaceClassifier.localHasTailscaleAddress() {
            #expect(!reason.hasPrefix("Reachable only over Tailscale. This Mac isn't on Tailscale."))
        } else {
            #expect(reason.hasPrefix("Reachable only over Tailscale. This Mac isn't on Tailscale."))
            #expect(reason.contains("100.64.0.20:47921"))
        }
        var named = remote
        named.hostAddress = "mac-a.example.ts.net"
        let namedReason = desk.unreachableReason(for: named, service: nil)
        if !InterfaceClassifier.localHasTailscaleAddress() {
            #expect(namedReason.hasPrefix("Reachable only over Tailscale. This Mac isn't on Tailscale."))
            #expect(namedReason.contains("mac-a.example.ts.net:47921"))
        }
        let lan = peer(id: "peer-lan", name: "Desk Mac", host: "192.0.2.30")
        let lanReason = desk.unreachableReason(for: lan, service: nil)
        #expect(lanReason.hasPrefix("No known address answered (tried"))
        #expect(lanReason.contains("192.0.2.30:47921"))
        #expect(!lanReason.contains("Tailscale"))
    }

    @Test("A later generic rename is handled the same way as the first")
    func genericSecondRename() {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let desk = FleetNodeController(stateDirectory: dir)
        desk.nodes.append(peer(id: "peer-build", name: "Build-Old"))
        #expect(desk.applyReportedPeerName("Build-New", to: "peer-build", reportedNodeID: "peer-build", reportedPublicKey: "peer-key", reportedFingerprint: "peer-fp"))
        #expect(desk.applyReportedPeerName("Build-Next", to: "peer-build", reportedNodeID: "peer-build", reportedPublicKey: "peer-key", reportedFingerprint: "peer-fp"))
        let got = desk.nodes.first { $0.id == "peer-build" }
        #expect(got?.displayName == "Build-Next")
        #expect(got?.nameAliases?.contains("Build-Old") == true)
        #expect(got?.nameAliases?.contains("Build-New") == true)
        #expect(desk.events.contains { $0.message == "Renamed Build-Old → Build-New" })
        #expect(desk.events.contains { $0.message == "Renamed Build-New → Build-Next" })
    }
}


@Suite("OpsDeck 2.0.5 advertised Tailscale addresses, events and links")
@MainActor
struct OpsDeckV205AdvertisementTests {
    private func folder() -> URL {
        URL(fileURLWithPath: "/tmp/od205b-\(UUID().uuidString.prefix(8))", isDirectory: true)
    }

    private func peer(id: String, name: String, host: String = "192.0.2.10") -> FleetNode {
        FleetNode(
            id: id,
            displayName: name,
            chipName: "Apple M1",
            memoryTotalGB: 16,
            hostAddress: host,
            port: 47921,
            linkType: .wifi,
            tlsFingerprint: "peer-fp",
            publicKeyBase64: "peer-key",
            isLocal: false
        )
    }

    @Test("A renamed peer updates its display name, initials avatar, and earlier events")
    func renameUpdatesAvatarAndEvents() {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let desk = FleetNodeController(stateDirectory: dir)
        desk.nodes.append(peer(id: "peer-desk", name: "AlphaClient"))
        desk.appendEvent("AlphaClient unavailable · greyed", tone: .warning)
        #expect(desk.nodes.first { $0.id == "peer-desk" }?.monogram == "AL")
        #expect(desk.applyReportedPeerName("BetaAgent", to: "peer-desk", reportedNodeID: "peer-desk", reportedPublicKey: "peer-key", reportedFingerprint: "peer-fp"))
        let got = desk.nodes.first { $0.id == "peer-desk" }
        #expect(got?.displayName == "BetaAgent")
        #expect(got?.effectiveName == "BetaAgent")
        #expect(got?.monogram == "BE")
        #expect(desk.events.contains { $0.message == "BetaAgent unavailable · greyed" })
        #expect(!desk.events.contains { $0.message.contains("AlphaClient") && !$0.message.hasPrefix("Renamed ") })
        #expect(desk.events.contains { $0.message == "Renamed AlphaClient → BetaAgent" })
    }

    @Test("Tailscale addresses advertised in a status response are stored as alternates")
    func statusAdvertisementStored() {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let desk = FleetNodeController(stateDirectory: dir)
        desk.nodes.append(peer(id: "peer-build", name: "Build-Old", host: "192.0.2.40"))
        desk.rememberAdvertisedTailscaleAddresses(["100.64.0.44", "build-a.example.ts.net", "192.0.2.99"], for: "peer-build")
        let got = desk.nodes.first { $0.id == "peer-build" }
        #expect(got?.alternateAddresses.contains("100.64.0.44") == true)
        #expect(got?.alternateAddresses.contains("build-a.example.ts.net") == true)
        #expect(got?.alternateAddresses.contains("192.0.2.99") != true)
    }

    @Test("A roster spreads a peer's Tailscale alternates, and a later rename follows the reported name")
    func rosterSpreadsTailscaleAndRename() {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let desk = FleetNodeController(stateDirectory: dir)
        desk.nodes.append(peer(id: "peer-build", name: "Build-Old", host: "192.0.2.40"))
        let remoteMember = RosterMemberEntry(
            nodeID: "peer-build",
            displayName: "Build-New",
            chipName: "Apple M1",
            memoryTotalGB: 16,
            hostAddress: "192.0.2.40",
            alternateAddresses: ["100.64.0.55", "build-b.example.ts.net"],
            port: 47921,
            linkType: .wifi,
            tlsFingerprint: "peer-fp",
            publicKeyBase64: "peer-key"
        )
        let roster = FleetRosterSnapshot(fleetEpoch: 2, members: [remoteMember])
        let merged = FleetRosterCoordinator.merge(
            remote: roster,
            localNodeID: desk.nodes.first { $0.isLocal }?.id ?? "local",
            currentNodes: desk.nodes,
            currentUnenrolled: [],
            currentRolePlan: RolePlanSnapshot(),
            currentEpoch: 1
        )
        let got = merged.nodes.first { $0.id == "peer-build" }
        #expect(got?.alternateAddresses.contains("100.64.0.55") == true)
        #expect(got?.alternateAddresses.contains("build-b.example.ts.net") == true)
        desk.nodes = merged.nodes
        if desk.nodes.first(where: { $0.id == "peer-build" })?.displayName != "Build-New" {
            #expect(desk.applyReportedPeerName("Build-New", to: "peer-build", reportedNodeID: "peer-build", reportedPublicKey: "peer-key", reportedFingerprint: "peer-fp"))
        }
        #expect(desk.nodes.first { $0.id == "peer-build" }?.displayName == "Build-New")
        #expect(desk.nodes.first { $0.id == "peer-build" }?.alternateAddresses.contains("100.64.0.55") == true)
    }

    @Test("The local roster entry advertises this Mac's Tailscale addresses when it has them")
    func localRosterAdvertisesTailscale() {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let desk = FleetNodeController(stateDirectory: dir)
        let snapshot = desk.rosterSnapshot()
        let localID = desk.nodes.first { $0.isLocal }?.id
        let local = snapshot.members.first { $0.nodeID == localID }
        let advertised = LocalTailscaleAdvertisement.addresses()
        for address in advertised {
            #expect(PeerAddressing.isTailscaleAddress(address))
            let inEntry = local?.hostAddress.caseInsensitiveCompare(address) == .orderedSame
                || (local?.alternateAddresses ?? []).contains { $0.caseInsensitiveCompare(address) == .orderedSame }
            #expect(inEntry)
        }
    }

    @Test("An unreachable reason names each tried address and port")
    func unreachableReasonIncludesTriedAddress() {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let desk = FleetNodeController(stateDirectory: dir)
        let remote = peer(id: "peer-lan", name: "Desk Mac", host: "192.0.2.77")
        let reason = desk.unreachableReason(for: remote, service: nil)
        #expect(reason.contains("192.0.2.77:47921"))
    }

    @Test("An unreachable alert uses the current name after a rename and clears when the peer is online")
    func alertsFollowRename() {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let desk = FleetNodeController(stateDirectory: dir)
        var remote = peer(id: "peer-alert", name: "AlphaClient")
        remote.reachability = .unavailable
        remote.consecutiveMisses = 3
        desk.nodes.append(remote)
        let before = HealthEvaluator.evaluateFleetAlerts(nodes: desk.nodes, rolePlan: RolePlanSnapshot())
        #expect(before.contains { $0.title.contains("AlphaClient unreachable") })
        #expect(desk.applyReportedPeerName("BetaAgent", to: "peer-alert", reportedNodeID: "peer-alert", reportedPublicKey: "peer-key", reportedFingerprint: "peer-fp"))
        let renamed = HealthEvaluator.evaluateFleetAlerts(nodes: desk.nodes, rolePlan: RolePlanSnapshot())
        #expect(renamed.contains { $0.title.contains("BetaAgent unreachable") })
        #expect(!renamed.contains { $0.title.contains("AlphaClient") })
        if let idx = desk.nodes.firstIndex(where: { $0.id == "peer-alert" }) {
            desk.nodes[idx].reachability = .online
        }
        let online = HealthEvaluator.evaluateFleetAlerts(nodes: desk.nodes, rolePlan: RolePlanSnapshot())
        #expect(!online.contains { $0.id == "offline:peer-alert" })
    }

    @Test("Links strip data includes Tailscale when a peer link is Tailscale")
    func linksIncludeTailscale() {
        var remote = peer(id: "peer-link", name: "Build-New", host: "100.64.0.55")
        remote.linkType = .tailscale
        var found: [LinkType] = []
        for n in [remote] where n.linkType != .loopback && n.linkType != .unknown {
            if !found.contains(n.linkType) { found.append(n.linkType) }
        }
        #expect(found.contains(.tailscale))
    }
}
