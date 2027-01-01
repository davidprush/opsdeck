import Foundation
import Testing
@testable import OpsDeckCore
@testable import OpsDeckLink
@testable import OpsDeckNode
@testable import OpsDeckRoles

@Suite("OpsDeck 2.0.4 ordered address fallback")
struct OpsDeckV204AddressOrderTests {

    @Test("User-configured address order is honored")
    func userConfiguredOrderIsHonored() {
        let service = OpsDeckLinkService(identity: NodeIdentity(), preferredPort: 49110)
        let peer = FleetNode(
            id: "peer-ordered",
            displayName: "Example Mac",
            chipName: "Apple M1",
            memoryTotalGB: 16,
            hostAddress: "100.64.0.10",
            alternateAddresses: ["192.0.2.10", "example-mac.local"],
            addressOrderLocked: true,
            port: 47921
        )
        let hosts = service.candidateEndpoints(for: peer).map(\.host)
        #expect(Array(hosts.prefix(3)) == ["100.64.0.10", "192.0.2.10", "example-mac.local"])
    }

    @Test("A dead first address falls through to the next, including a Tailscale-style address")
    func deadFirstAddressFallsThroughToTailscale() async throws {
        let serverIdentity = NodeIdentity()
        let clientIdentity = NodeIdentity()
        let psk = "opsdeck-204-fallback-psk"
        let port = UInt16.random(in: 49120...49240)
        let server = OpsDeckLinkService(identity: serverIdentity, preferredPort: port, fleetPSK: psk)
        server.telemetryProvider = { NodeTelemetrySnapshot(cpuPercent: 8, ramUsedGB: 4, ramTotalGB: 16) }
        try server.start(enableBonjour: false)
        defer { server.stop() }
        let client = OpsDeckLinkService(identity: clientIdentity, preferredPort: port + 1, fleetPSK: psk)
        try client.start(enableBonjour: false)
        defer { client.stop() }
        for _ in 0..<30 where !(server.isListening && client.isListening) {
            try? await Task.sleep(for: .milliseconds(50))
        }

        // Stale LAN and .local addresses come first. The reachable endpoint is loopback, standing in for
        // the later Tailscale address in the configured order. The Tailscale-style address is kept in the list.
        let peer = FleetNode(
            id: serverIdentity.nodeID,
            displayName: "Example Mac",
            chipName: "Apple M1",
            memoryTotalGB: 16,
            hostAddress: "192.0.2.10",
            alternateAddresses: ["example-mac.local", "100.64.0.10", "127.0.0.1"],
            addressOrderLocked: true,
            port: server.listeningPort,
            tlsFingerprint: serverIdentity.tlsFingerprint,
            publicKeyBase64: serverIdentity.publicKeyBase64
        )
        let candidates = client.candidateEndpoints(for: peer).map(\.host)
        #expect(candidates.prefix(4).elementsEqual(["192.0.2.10", "example-mac.local", "100.64.0.10", "127.0.0.1"]))
        #expect(candidates.contains("100.64.0.10"))

        let probed = try await client.probePeerStatus(node: peer, timeoutSeconds: 0.6)
        #expect(probed.resolvedHost == "127.0.0.1")
        #expect(client.stickyEndpoint(for: peer.id)?.host == "127.0.0.1")
    }

    @Test("Sticky promotion does not reorder a user-configured address list")
    @MainActor
    func stickyPromotionDoesNotReorderConfiguredList() async throws {
        let tmpDesk = FileManager.default.temporaryDirectory.appendingPathComponent("opsdeck-204-desk-\(UUID().uuidString)", isDirectory: true)
        let tmpPeer = FileManager.default.temporaryDirectory.appendingPathComponent("opsdeck-204-peer-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: tmpDesk)
            try? FileManager.default.removeItem(at: tmpPeer)
        }
        let port = UInt16.random(in: 49250...49340)
        let peer = FleetNodeController(stateDirectory: tmpPeer, preferredPort: port + 1)
        try peer.start(enableBonjour: false)
        defer { peer.stop() }
        for _ in 0..<30 where !peer.isListening { try? await Task.sleep(for: .milliseconds(50)) }

        let desk = FleetNodeController(stateDirectory: tmpDesk, preferredPort: port)
        try desk.start(enableBonjour: false)
        defer { desk.stop() }
        for _ in 0..<30 where !desk.isListening { try? await Task.sleep(for: .milliseconds(50)) }

        try await desk.link(host: "127.0.0.1", port: peer.listeningPort, code: peer.pairingCode, expectedFingerprint: nil)
        let configured = ["192.0.2.20", "example-mac.local", "100.64.0.20", "127.0.0.1"]
        desk.setOrderedAddresses(configured, for: peer.localNodeID)
        #expect(desk.orderedAddresses(for: peer.localNodeID) == configured)

        await desk.checkFleet()
        let after = desk.orderedAddresses(for: peer.localNodeID)
        #expect(Array(after.prefix(configured.count)) == configured)
        #expect(after.dropFirst(configured.count).allSatisfy { PeerAddressing.isTailscaleAddress($0) })
        #expect(desk.nodes.first(where: { $0.id == peer.localNodeID })?.addressOrderLocked == true)
        #expect(desk.nodes.first(where: { $0.id == peer.localNodeID })?.isOnline == true)
    }

    @Test("Roster merge preserves a user-configured ordered address list")
    func rosterMergePreservesConfiguredList() {
        let local = FleetNode(id: "local-a", displayName: "Desk", chipName: "Apple M2", memoryTotalGB: 32, hostAddress: "127.0.0.1", isLocal: true)
        let peer = FleetNode(
            id: "peer-b",
            displayName: "Example Mac",
            chipName: "Apple M1",
            memoryTotalGB: 16,
            hostAddress: "100.64.0.30",
            alternateAddresses: ["192.0.2.30", "example-mac.local"],
            addressOrderLocked: true,
            port: 47921,
            isLocal: false,
            reachability: .unavailable
        )
        let remote = RosterMemberEntry(
            nodeID: "peer-b",
            displayName: "Example Mac",
            chipName: "Apple M1",
            memoryTotalGB: 16,
            hostAddress: "198.51.100.30",
            alternateAddresses: ["198.51.100.31"],
            port: 47921,
            linkType: .ethernet,
            tlsFingerprint: "fp",
            publicKeyBase64: "pk"
        )
        let merged = FleetRosterCoordinator.merge(
            remote: FleetRosterSnapshot(fleetEpoch: 2, members: [remote], unenrolledIDs: [], rolePlan: RolePlanSnapshot()),
            localNodeID: "local-a",
            currentNodes: [local, peer],
            currentUnenrolled: [],
            currentRolePlan: RolePlanSnapshot(),
            currentEpoch: 1
        )
        let got = merged.nodes.first(where: { $0.id == "peer-b" })
        #expect(got?.hostAddress == "100.64.0.30")
        #expect(got?.alternateAddresses.prefix(2).elementsEqual(["192.0.2.30", "example-mac.local"]) == true)
        #expect(got?.addressOrderLocked == true)
    }

    @Test("Candidate cap keeps a Tailscale endpoint that stale addresses would otherwise push out")
    func candidateCapKeepsTailscaleEndpoint() {
        let stale = (1...12).map { "192.0.2.\($0)" }
        let candidates = stale.enumerated().map { (host: $0.element, port: UInt16(47921)) } + [(host: "100.64.0.40", port: 47921)]
        let capped = OpsDeckLinkService.cappedCandidates(candidates, limit: 12)
        #expect(capped.contains(where: { $0.host == "100.64.0.40" }))
        #expect(PeerAddressing.isTailscaleAddress("100.64.0.40"))
        #expect(PeerAddressing.isTailscaleAddress("mac-a.example.ts.net"))
        #expect(!PeerAddressing.isTailscaleAddress("192.0.2.1"))
    }

    @Test("Nothing depends on a specific machine name")
    func nothingDependsOnSpecificMachineName() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sources = root.appendingPathComponent("Sources")
        var hits: [String] = []
        let enumerator = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            let legacy = ["Air", "Client"].joined()
            if text.range(of: legacy, options: .caseInsensitive) != nil {
                hits.append(url.lastPathComponent)
            }
        }
        #expect(hits.isEmpty)
    }
}
