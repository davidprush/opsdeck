import Foundation
import Testing
@testable import OpsDeckCore
@testable import OpsDeckLink
@testable import OpsDeckTelemetry
@testable import OpsDeckRoles
@testable import OpsDeckHealth
@testable import OpsDeckAssistant
@testable import OpsDeckUI

@Suite("OpsDeck v1 Full Verification Suite")
struct OpsDeckTests {

    @Test("Ed25519 identity signing, TLS fingerprint pinning, and 6-digit HMAC proof")
    func testCryptoAndPairingAuth() throws {
        let idA = NodeIdentity(nodeID: "node-a")
        let idB = NodeIdentity(nodeID: "node-b")
        let snap = NodeTelemetrySnapshot(cpuPercent: 14, ramUsedGB: 24, ramTotalGB: 64)
        let env = try idA.sign(snap)

        #expect(env.verify(expectedFingerprint: idA.tlsFingerprint))
        #expect(!env.verify(expectedFingerprint: idB.tlsFingerprint))

        let code = PairingCodeAuth.generateSixDigitCode()
        #expect(PairingCodeAuth.isValidSixDigitCode(code))
        #expect(!PairingCodeAuth.isValidSixDigitCode("12345"))
        #expect(!PairingCodeAuth.isValidSixDigitCode("abcdef"))

        let nonce = PairingCodeAuth.generateNonce()
        let proof = PairingCodeAuth.computeProof(
            code: code,
            nonce: nonce,
            clientFingerprint: idA.tlsFingerprint,
            serverFingerprint: idB.tlsFingerprint
        )
        #expect(PairingCodeAuth.verifyProof(proof, code: code, nonce: nonce, clientFingerprint: idA.tlsFingerprint, serverFingerprint: idB.tlsFingerprint))
        #expect(!PairingCodeAuth.verifyProof(proof, code: "000000", nonce: nonce, clientFingerprint: idA.tlsFingerprint, serverFingerprint: idB.tlsFingerprint))
    }

    @Test("User-defined role classes, assign, move, share, merge, held-role move, and undo")
    func testRolePlanningAndUndo() {
        let studio = FleetNode(id: "mac-studio", displayName: "Mac Studio", chipName: "M2 Ultra", memoryTotalGB: 192, isLocal: true, reachability: .online)
        let mbp = FleetNode(id: "macbook-pro", displayName: "MacBook Pro", chipName: "M3 Max", memoryTotalGB: 64, isLocal: false, reachability: .online)
        let mba = FleetNode(id: "macbook-air", displayName: "MacBook Air", chipName: "M2", memoryTotalGB: 16, isLocal: false, reachability: .unavailable)
        let nodes = [studio, mbp, mba]

        var plan = RolePlanSnapshot()
        #expect(plan.roles.isEmpty) // Fresh install has no predefined roles

        let r1 = RolePlanner.defineRole(in: plan, name: "Library host", roleClass: .service)
        #expect(r1.didChange)
        plan = r1.snapshot
        let r2 = RolePlanner.defineRole(in: plan, name: "Workstation", roleClass: .pinned)
        plan = r2.snapshot
        let r3 = RolePlanner.defineRole(in: plan, name: "App host", roleClass: .service)
        plan = r3.snapshot
        let r4 = RolePlanner.defineRole(in: plan, name: "Remote access", roleClass: .client)
        plan = r4.snapshot
        let r5 = RolePlanner.defineRole(in: plan, name: "Media production", roleClass: .capability)
        plan = r5.snapshot
        let r6 = RolePlanner.defineRole(in: plan, name: "Desk rack", roleClass: .label)
        plan = r6.snapshot
        #expect(plan.roles.count == 6)

        let libID = plan.roles[0].id
        let appID = plan.roles[2].id

        // Assign to offline MacBook Air to test held roles
        let assigned = RolePlanner.apply(.assign(roleID: libID, toNodeID: mba.id), to: plan, nodes: nodes)
        plan = assigned.snapshot
        #expect(plan.heldRoles(in: nodes).count == 1)

        // Move held role to MacBook Pro & verify Undo
        let movedHeld = RolePlanner.apply(.moveHeld(roleID: libID, fromOfflineNodeID: mba.id, toOnlineNodeID: mbp.id), to: plan, nodes: nodes)
        #expect(movedHeld.didChange)
        #expect(movedHeld.snapshot.nodeIDs(for: libID) == [mbp.id])
        #expect(movedHeld.snapshot.heldRoles(in: nodes).isEmpty)

        // Undo restores held role on MacBook Air
        let undone = RolePlanner.undo(movedHeld.undoRecord!)
        #expect(undone.nodeIDs(for: libID) == [mba.id])

        // Share role across two Macs
        let shared = RolePlanner.apply(.share(roleID: libID, additionalNodeID: studio.id), to: movedHeld.snapshot, nodes: nodes)
        #expect(Set(shared.snapshot.nodeIDs(for: libID)) == Set([mbp.id, studio.id]))

        // Merge App host into Library host
        let assignApp = RolePlanner.apply(.assign(roleID: appID, toNodeID: studio.id), to: shared.snapshot, nodes: nodes)
        let merged = RolePlanner.apply(.merge(sourceRoleID: appID, intoRoleID: libID), to: assignApp.snapshot, nodes: nodes)
        #expect(merged.didChange)
        #expect(!merged.snapshot.roles.contains(where: { $0.id == appID }))
        #expect(Set(merged.snapshot.nodeIDs(for: libID)) == Set([mbp.id, studio.id]))
    }

    @Test("Reachability hysteresis, flat epoch, inherited fleet membership, and local node invariant")
    func testRosterHysteresisInheritanceAndLocalInvariant() {
        let local = FleetNode(id: "local-1", displayName: "Mac Studio", chipName: "M2 Ultra", memoryTotalGB: 192, isLocal: true, reachability: .online)
        let peerA = FleetNode(id: "peer-a", displayName: "MacBook Pro", chipName: "M3 Max", memoryTotalGB: 64, isLocal: false, reachability: .online)
        var nodes = [local, peerA]

        // 2 misses keep peerA online (hysteresis = 3)
        nodes = FleetRosterCoordinator.recordProbeFailure(nodeID: peerA.id, in: nodes)
        #expect(nodes[1].isOnline)
        nodes = FleetRosterCoordinator.recordProbeFailure(nodeID: peerA.id, in: nodes)
        #expect(nodes[1].isOnline)
        // 3rd miss marks peerA unavailable
        nodes = FleetRosterCoordinator.recordProbeFailure(nodeID: peerA.id, in: nodes)
        #expect(!nodes[1].isOnline)

        // Probe failure on local node NEVER marks local offline
        nodes = FleetRosterCoordinator.recordProbeFailure(nodeID: local.id, in: nodes)
        nodes = FleetRosterCoordinator.recordProbeFailure(nodeID: local.id, in: nodes)
        nodes = FleetRosterCoordinator.recordProbeFailure(nodeID: local.id, in: nodes)
        #expect(nodes[0].isOnline)

        // Recovery on first success
        nodes = FleetRosterCoordinator.recordProbeSuccess(nodeID: peerA.id, telemetry: NodeTelemetrySnapshot(cpuPercent: 12), rttMs: 1.2, in: nodes)
        #expect(nodes[1].isOnline)
        #expect(nodes[1].consecutiveMisses == 0)

        // Inherited membership + local node invariant even if remote lists local in unenrolledIDs
        let peerC = RosterMemberEntry(
            nodeID: "peer-c",
            displayName: "MacBook Air",
            chipName: "M2",
            memoryTotalGB: 16,
            hostAddress: "macbook-air.local",
            port: 47921,
            linkType: .wifi,
            tlsFingerprint: "cccc",
            publicKeyBase64: ""
        )
        let remoteRoster = FleetRosterSnapshot(
            fleetEpoch: 5,
            members: [RosterMemberEntry(node: peerA), peerC],
            unenrolledIDs: [local.id], // malicious/stale attempt to unenroll local
            rolePlan: RolePlanSnapshot(roles: [FleetRole(id: "r1", name: "App host", roleClass: .service)], assignments: ["r1": ["peer-a"]])
        )
        let merged = FleetRosterCoordinator.merge(
            remote: remoteRoster,
            localNodeID: local.id,
            currentNodes: nodes,
            currentUnenrolled: [],
            currentRolePlan: RolePlanSnapshot(),
            currentEpoch: 1
        )
        #expect(merged.nodes.contains(where: { $0.id == local.id })) // local node invariant!
        #expect(merged.inheritedNodeIDs == ["peer-c"])
        #expect(merged.nodes.contains(where: { $0.id == "peer-c" }))
        #expect(merged.fleetEpoch == 5)
        #expect(merged.didApplyRemotePlan)
    }

    @Test("Atomic persistence across relaunch, offline reconstruction, and Reset Local Fleet")
    func testPersistenceAcrossRelaunchAndReset() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("opsdeck-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = FleetPersistenceStore(directoryURL: tmpDir)
        let identity = store.loadOrCreateIdentity()
        var state = store.load()
        state.fleetEpoch = 4
        state.peers = [
            PersistedPeerRecord(
                id: "peer-1",
                displayName: "MacBook Pro",
                chipName: "M3 Max",
                memoryTotalGB: 64,
                hostAddress: "macbook-pro.local",
                port: 47921,
                linkType: .thunderbolt,
                tlsFingerprint: "deadbeef",
                publicKeyBase64: "",
                fleetPSK: "test-psk"
            )
        ]
        state.roles = [PersistedRoleRecord(id: "r-lib", name: "Library host", roleClassRaw: "service")]
        state.roleAssignments = ["r-lib": ["peer-1"]]
        try store.save(state)

        // Simulate fresh relaunch with new store instance
        let store2 = FleetPersistenceStore(directoryURL: tmpDir)
        let reloadedIdentity = store2.loadOrCreateIdentity()
        #expect(reloadedIdentity.nodeID == identity.nodeID)
        #expect(reloadedIdentity.tlsFingerprint == identity.tlsFingerprint)

        let reloaded = store2.load()
        #expect(reloaded.fleetEpoch == 4)
        #expect(reloaded.peers.count == 1)
        let offlineNode = reloaded.peers[0].toOfflineFleetNode()
        #expect(!offlineNode.isOnline)
        #expect(offlineNode.reachability == .unavailable)

        // Reset Local Fleet clears peers/roles while preserving identity
        let resetState = try store2.resetLocalFleet()
        #expect(resetState.peers.isEmpty)
        #expect(resetState.roles.isEmpty)
        #expect(resetState.identity?.nodeID == identity.nodeID)
    }

    @Test("Pure userland telemetry sampler collects real macOS metrics")
    func testUserlandTelemetrySampler() {
        let collector = UserlandTelemetryCollector()
        let snap = collector.sample()
        #expect(snap.ramTotalGB >= 8)
        #expect(snap.ramUsedGB >= 0 && snap.ramUsedGB <= snap.ramTotalGB)
        #expect(snap.cpuPercent >= 0 && snap.cpuPercent <= 100)
        #expect(snap.gpuPercent >= 0 && snap.gpuPercent <= 100)
        #expect(snap.uptimeSeconds > 0)
    }

    @Test("Health evaluator, alerts, optional HiveDeck bridge, and advisory-only Assistant")
    func testHealthAlertsHiveDeckAndAssistant() {
        let studio = FleetNode(
            id: "s1",
            displayName: "Mac Studio",
            chipName: "M2 Ultra",
            memoryTotalGB: 192,
            linkType: .thunderbolt,
            isLocal: true,
            reachability: .online,
            telemetry: NodeTelemetrySnapshot(cpuPercent: 10, ramUsedGB: 60, ramTotalGB: 192, swapUsedGB: 0, gpuPercent: 15)
        )
        let air = FleetNode(
            id: "a1",
            displayName: "MacBook Air",
            chipName: "M2",
            memoryTotalGB: 16,
            linkType: .wifi,
            isLocal: false,
            reachability: .unavailable
        )
        let role = FleetRole(id: "r1", name: "Library host", roleClass: .service)
        let plan = RolePlanSnapshot(roles: [role], assignments: ["r1": ["a1"]])

        let alerts = HealthEvaluator.evaluateFleetAlerts(nodes: [studio, air], rolePlan: plan)
        #expect(alerts.contains(where: { $0.id == "offline:a1" }))

        // Absent HiveDeck returns .unavailable without crashing
        let absent = HiveDeckStatusBridge.probe(customAppPaths: ["/nonexistent/HiveDeck.app"])
        #expect(!absent.isAvailable)

        // Assistant generates advisory held-role hint without mutating plan
        let assistant = OpsDeckAssistantEngine()
        let report = assistant.generateAdvisory(nodes: [studio, air], rolePlan: plan, alerts: alerts)
        #expect(!report.hints.isEmpty)
        #expect(report.hints.first?.suggestedAction == .moveHeld(roleID: "r1", fromOfflineNodeID: "a1", toOnlineNodeID: "s1"))
        #expect(!report.healthSummary.isEmpty)
    }

    @Test("Live two-instance 6-digit TLS-pinned pairing, signed status probe, and roster sync")
    func testTwoInstanceLivePairingAndSync() async throws {
        let idA = NodeIdentity(nodeID: "inst-a")
        let idB = NodeIdentity(nodeID: "inst-b")
        let infoA = LocalHostInfo(displayName: "Mac Studio", chipName: "M2 Ultra", coreCount: 24, memoryTotalGB: 192, modelIdentifier: "Mac14,14")
        let infoB = LocalHostInfo(displayName: "MacBook Pro", chipName: "M3 Max", coreCount: 16, memoryTotalGB: 64, modelIdentifier: "Mac15,9")

        let portA: UInt16 = 47941
        let portB: UInt16 = 47942

        let svcA = OpsDeckLinkService(identity: idA, localInfo: infoA, preferredPort: portA)
        let svcB = OpsDeckLinkService(identity: idB, localInfo: infoB, preferredPort: portB)

        let sharedRole = FleetRole(id: "role-lib", name: "Library host", roleClass: .service)
        svcA.telemetryProvider = { NodeTelemetrySnapshot(cpuPercent: 11, ramUsedGB: 40, ramTotalGB: 192) }
        svcB.telemetryProvider = { NodeTelemetrySnapshot(cpuPercent: 22, ramUsedGB: 20, ramTotalGB: 64) }
        svcA.rosterProvider = {
            FleetRosterSnapshot(
                fleetEpoch: 2,
                members: [
                    RosterMemberEntry(
                        nodeID: idA.nodeID,
                        displayName: infoA.displayName,
                        chipName: infoA.chipName,
                        memoryTotalGB: infoA.memoryTotalGB,
                        hostAddress: "127.0.0.1",
                        port: portA,
                        linkType: .loopback,
                        tlsFingerprint: idA.tlsFingerprint,
                        publicKeyBase64: idA.publicKeyBase64
                    )
                ],
                rolePlan: RolePlanSnapshot(roles: [sharedRole], assignments: [sharedRole.id: [idA.nodeID]])
            )
        }

        try svcA.start(enableBonjour: false)
        try svcB.start(enableBonjour: false)
        defer {
            svcA.stop()
            svcB.stop()
        }
        try await Task.sleep(for: .milliseconds(200))

        // 1. Wrong 6-digit code must be rejected
        let validCode = svcA.currentPairingCode()
        let wrongCode = validCode == "111111" ? "222222" : "111111"
        var rejected = false
        do {
            _ = try await svcB.pairWithPeer(host: "127.0.0.1", port: portA, code: wrongCode)
        } catch {
            rejected = true
        }
        #expect(rejected)

        // 2. Valid 6-digit TLS-pinned pairing succeeds and brings in role plan
        let outcome = try await svcB.pairWithPeer(
            host: "127.0.0.1",
            port: portA,
            code: validCode,
            expectedFingerprint: idA.shortFingerprint
        )
        #expect(outcome.node.id == idA.nodeID)
        #expect(outcome.node.tlsFingerprint == idA.tlsFingerprint)
        #expect(outcome.verifiedRoster?.payload.rolePlan.roles.first?.name == "Library host")

        // 3. Signed live telemetry probe succeeds
        let probed = try await svcB.probePeerStatus(node: outcome.node)
        #expect(Int(probed.telemetry.cpuPercent.rounded()) == 11)
        #expect(probed.rttMs > 0)
    }

    @Test("Layout metrics fit whole rows and stay legible at every supported window size")
    func testDeckLayoutMetrics() {
        // Content areas for 860x640, 1280x800 and 1440x900 windows.
        let tight = DeckMetrics(contentSize: CGSize(width: 836, height: 540))
        let medium = DeckMetrics(contentSize: CGSize(width: 1248, height: 680))
        let large = DeckMetrics(contentSize: CGSize(width: 1408, height: 775))
        #expect(tight.isTight)
        #expect(!medium.isTight)
        #expect(tight.scale < medium.scale && medium.scale < large.scale)
        #expect(tight.f(11.5, floor: 10.5) >= 10.5)
        #expect(DeckMetrics(scale: 0.1).scale == DeckMetrics.minimumScale)
        #expect(DeckMetrics(scale: 9).scale == DeckMetrics.maximumScale)

        // A feed only ever shows entries that fit completely.
        let shown = DeckMetrics.wholeRows(available: 200, count: 20, rowHeight: 32)
        #expect(shown == 6)
        #expect(CGFloat(shown) * 32 <= 200)
        #expect(DeckMetrics.wholeRows(available: 200, count: 3, rowHeight: 32) == 3)
        #expect(DeckMetrics.wholeRows(available: 0, count: 3, rowHeight: 32) == 0)

        // Rows stretch to fill the space, within their readable range.
        #expect(DeckMetrics.rowHeight(available: 210, count: 7, spacing: 0, min: 16, max: 40) == 30)
        #expect(DeckMetrics.rowHeight(available: 50, count: 7, spacing: 0, min: 16, max: 40) == 16)
        #expect(DeckMetrics.rowHeight(available: 900, count: 2, spacing: 0, min: 16, max: 40) == 40)
    }
}
