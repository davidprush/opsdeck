import Foundation
import Testing
@testable import OpsDeckCore

@Suite("Offline Mac link pill")
struct OfflineLinkLabelTests {
    func node(host: String, alternates: [String] = [], locked: Bool? = nil, link: LinkType, detail: String = "") -> FleetNode {
        FleetNode(id: "peer", displayName: "Example Mac", chipName: "Apple M1", memoryTotalGB: 16,
                  hostAddress: host, alternateAddresses: alternates, addressOrderLocked: locked,
                  port: 47921, linkType: link, linkDetail: detail,
                  tlsFingerprint: "fp", publicKeyBase64: "pk", reachability: .unavailable)
    }

    @Test("Each link type has its own offline label, and an unknown type reads LAST SEEN")
    func labelsForEachType() {
        #expect(LinkType.thunderbolt.lastViaLabel == "LAST TB")
        #expect(LinkType.ethernet.lastViaLabel == "LAST ETH")
        #expect(LinkType.wifi.lastViaLabel == "LAST WI-FI")
        #expect(LinkType.vpn.lastViaLabel == "LAST VPN")
        #expect(LinkType.tailscale.lastViaLabel == "LAST TAILSCALE")
        #expect(LinkType.unknown.lastViaLabel == "LAST SEEN")
    }

    @Test("An offline Mac last reached over Tailscale reads LAST TAILSCALE, including older saved records")
    func tailscaleOfflineLabel() {
        let unreachable = "No known address answered (tried 1)."
        #expect(node(host: "100.64.0.10", link: .tailscale, detail: unreachable).offlineLinkLabel == "LAST TAILSCALE")
        #expect(node(host: "100.64.0.10", link: .wifi, detail: unreachable).offlineLinkLabel == "LAST TAILSCALE")
        #expect(node(host: "mac-a.example.ts.net", link: .wifi).offlineLinkLabel == "LAST TAILSCALE")
        #expect(node(host: "192.0.2.10", alternates: ["100.64.0.10"], locked: true, link: .wifi,
                     detail: "via Tailscale").offlineLinkLabel == "LAST TAILSCALE")
        #expect(node(host: "100.64.0.10", alternates: ["mac-a.example.ts.net"], locked: true,
                     link: .wifi).offlineLinkLabel == "LAST TAILSCALE")
    }

    @Test("Other offline labels keep the recorded link type")
    func otherOfflineLabels() {
        #expect(node(host: "192.0.2.10", link: .wifi).offlineLinkLabel == "LAST WI-FI")
        #expect(node(host: "192.0.2.10", alternates: ["100.64.0.10"], link: .wifi).offlineLinkLabel == "LAST WI-FI")
        // A user-set order starts with Tailscale, but the last working link was Wi-Fi.
        #expect(node(host: "100.64.0.10", alternates: ["192.0.2.10"], locked: true, link: .wifi).offlineLinkLabel == "LAST WI-FI")
        #expect(node(host: "192.0.2.10", link: .ethernet).offlineLinkLabel == "LAST ETH")
        #expect(node(host: "192.0.2.10", link: .unknown).offlineLinkLabel == "LAST SEEN")
        #expect(node(host: "192.0.2.10", link: .unknown, detail: "via THUNDERBOLT").offlineLinkLabel == "LAST TB")
    }
}
