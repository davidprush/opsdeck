import Foundation
import Testing
@testable import OpsDeckCore
@testable import OpsDeckLink
@testable import OpsDeckNode

@Suite("OpsDeck 2.0.5 follow-up fallback order and pairing report")
struct OpsDeckV205FollowupTests {
    private let localSubnets = [LocalLANSubnet("192.168.50.10", mask: "255.255.255.0")!]

    private func peer(host: String, alternates: [String], link: LinkType, locked: Bool? = nil) -> FleetNode {
        FleetNode(
            id: "peer-followup",
            displayName: "Example Mac",
            chipName: "Apple M1",
            memoryTotalGB: 16,
            hostAddress: host,
            alternateAddresses: alternates,
            addressOrderLocked: locked,
            port: 47921,
            linkType: link
        )
    }

    private var alternates: [String] {
        ["example-mac.local", "192.168.50.30", "100.64.0.30", "build-a.example.ts.net"]
    }

    @Test("Tailscale alternates come before LAN when the last working link was Tailscale")
    func tailscaleLastLinkPrefersTailscale() {
        let service = OpsDeckLinkService(identity: NodeIdentity(), preferredPort: 49112)
        let node = peer(host: "100.64.0.20", alternates: alternates, link: .tailscale)
        let hosts = service.candidateEndpoints(for: node, localSubnets: localSubnets).map(\.host)
        #expect(Array(hosts.prefix(5)) == ["100.64.0.20", "100.64.0.30", "build-a.example.ts.net", "192.168.50.30", "example-mac.local"])
    }

    @Test("Tailscale alternates come before LAN when the peer has no address on a current local subnet")
    func offSubnetPeerPrefersTailscale() {
        let service = OpsDeckLinkService(identity: NodeIdentity(), preferredPort: 49113)
        let node = peer(
            host: "192.0.2.10",
            alternates: ["example-mac.local", "198.51.100.20", "100.64.0.30"],
            link: .wifi
        )
        let hosts = service.candidateEndpoints(for: node, localSubnets: localSubnets).map(\.host)
        #expect(Array(hosts.prefix(4)) == ["192.0.2.10", "100.64.0.30", "198.51.100.20", "example-mac.local"])
    }

    @Test("A normal LAN peer keeps LAN alternates before Tailscale")
    func normalLANPeerKeepsLANFirst() {
        let service = OpsDeckLinkService(identity: NodeIdentity(), preferredPort: 49114)
        let node = peer(host: "192.168.50.20", alternates: alternates, link: .wifi)
        let hosts = service.candidateEndpoints(for: node, localSubnets: localSubnets).map(\.host)
        #expect(Array(hosts.prefix(5)) == ["192.168.50.20", "192.168.50.30", "100.64.0.30", "build-a.example.ts.net", "example-mac.local"])

        let thunderbolt = peer(host: "192.168.50.20", alternates: ["169.254.10.20"] + alternates, link: .wifi)
        let tbHosts = service.candidateEndpoints(for: thunderbolt, localSubnets: localSubnets).map(\.host)
        if InterfaceClassifier.activeNonLoopbackLinkTypes().contains(.thunderbolt) {
            #expect(Array(tbHosts.prefix(3)) == ["192.168.50.20", "169.254.10.20", "192.168.50.30"])
        }
    }

    @Test("A user-locked address order is followed exactly even for a Tailscale peer")
    func lockedOrderIgnoresTailscalePreference() {
        let service = OpsDeckLinkService(identity: NodeIdentity(), preferredPort: 49115)
        let node = peer(host: "192.0.2.10", alternates: alternates, link: .tailscale, locked: true)
        let hosts = service.candidateEndpoints(for: node, localSubnets: localSubnets).map(\.host)
        #expect(hosts == ["192.0.2.10"] + alternates)
    }

    @Test("The pairing report does not run the Tailscale CLI in tests and leaves the main actor free")
    @MainActor
    func pairingReportDoesNotBlock() async {
        let dir = URL(fileURLWithPath: "/tmp/od205f-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let node = FleetNodeController(stateDirectory: dir)
        let report = NodeReport(node: node, kind: nil)

        let start = ContinuousClock.now
        let immediate = report.pairing()
        let elapsed = start.duration(to: .now)
        #expect(immediate.contains(node.pairingCode))
        #expect(elapsed < .milliseconds(900))

        async let pair = report.pairingAsync()
        var mainActorRan = false
        let other = Task { @MainActor in mainActorRan = true }
        let text = await pair
        await other.value
        #expect(mainActorRan)
        #expect(text.contains(node.pairingCode))
        #expect(!text.contains(".ts.net"))
        let resolved = await LocalTailscaleAdvertisement.magicDNSName()
        #expect(resolved == nil)
    }
}
