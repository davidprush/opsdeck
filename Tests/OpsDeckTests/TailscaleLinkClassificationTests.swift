import Foundation
import Network
import Testing
@testable import OpsDeckCore
@testable import OpsDeckLink

@Suite("Tailscale link classification")
struct TailscaleLinkClassificationTests {
    @Test("Tailscale names and addresses are classified as Tailscale, while LAN addresses are not")
    func tailscaleAndLANAddresses() {
        for host in ["mac-a.example.ts.net", "MAC-A.EXAMPLE.TS.NET", "100.64.0.10", "100.64.200.3", "100.127.255.10"] {
            for path in [LinkType.ethernet, .wifi, .unknown] {
                let link = OpsDeckLinkService.linkType(host: host, pathType: path)
                #expect(link == .tailscale)
                #expect(link.badgeLabel == "TAILSCALE")
                #expect(link.viaLabel == "VIA TAILSCALE")
            }
            let connection = NWConnection(host: NWEndpoint.Host(host), port: 47921, using: .tcp)
            #expect(OpsDeckLinkService.linkType(for: connection, host: host) == .tailscale)
        }

        for host in ["192.0.2.10", "198.51.100.20", "example-mac.local", "100.63.255.10", "100.128.0.10"] {
            let link = OpsDeckLinkService.linkType(host: host, pathType: .ethernet)
            #expect(link == .ethernet)
            #expect(link != .tailscale)
        }
        #expect(OpsDeckLinkService.linkType(host: "192.0.2.10", pathType: .wifi) == .wifi)
        #expect(OpsDeckLinkService.linkType(host: "127.0.0.1", pathType: .ethernet) == .loopback)
    }

    @Test("Roster entries keep a Tailscale link compatible with older signed roster readers")
    func rosterCompatibility() throws {
        let node = FleetNode(id: "peer-ts", displayName: "Example Mac", chipName: "Apple M1", memoryTotalGB: 16,
                             hostAddress: "100.64.0.10", port: 47921, linkType: .tailscale,
                             tlsFingerprint: "fp", publicKeyBase64: "pk")
        let entry = RosterMemberEntry(node: node)
        let data = try JSONEncoder().encode(entry)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["linkType"] as? String == "vpn")
        let decoded = try JSONDecoder().decode(RosterMemberEntry.self, from: data)
        #expect(decoded.toOfflineFleetNode().linkType == .tailscale)
        let saved = try JSONDecoder().decode(LinkType.self, from: JSONEncoder().encode(LinkType.tailscale))
        #expect(saved == .tailscale)

        let signer = NodeIdentity()
        let signed = try signer.sign(FleetRosterSnapshot(fleetEpoch: 1, members: [entry]))
        let received = try JSONDecoder().decode(SignedStatusEnvelope<FleetRosterSnapshot>.self, from: JSONEncoder().encode(signed))
        #expect(received.verify())
    }
}
