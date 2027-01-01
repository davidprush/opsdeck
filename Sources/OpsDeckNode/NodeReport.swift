import Foundation
import SystemConfiguration
import OpsDeckCore
import OpsDeckLink
import OpsDeckRoles
import OpsDeckHealth

/// Terminal text for a node.
@MainActor
struct NodeReport {
    let node: FleetNodeController
    let kind: NodeKind?

    private var nodeLine: String {
        guard let kind else { return "not running, saved state only. Start it with opsdeckctl serve." }
        return "\(kind.label), pid \(getpid()), \(node.isListening ? "listening on port \(node.listeningPort)" : "NOT listening")"
    }

    func pairing() -> String {
        pairing(reachableNames: LocalNames.reachable())
    }

    /// Suspends while the shared background lookup finds the MagicDNS name, leaving the main actor free.
    func pairingAsync() async -> String {
        let magic = await LocalTailscaleAdvertisement.magicDNSName()
        return pairing(reachableNames: LocalNames.reachable(resolvedMagicDNS: magic))
    }

    func pairing(reachableNames: [String]) -> String {
        var lines = ["OPSDECK PAIRING · \(localName)"]
        lines += table([
            ["Code", node.pairingCode],
            ["Port", "\(node.listeningPort)"],
            ["Fingerprint", node.localIdentity.formattedFingerprint],
            ["", node.localIdentity.tlsFingerprint],
            ["Node", nodeLine]
        ])
        for (index, name) in reachableNames.enumerated() {
            lines += table([[index == 0 ? "Reachable at" : "", name]])
        }
        lines.append("In OpsDeck on the other Mac, add a Mac with one of these names, the port and the code.")
        return lines.joined(separator: "\n")
    }

    func status() -> String {
        var lines = ["OPSDECK STATUS · \(localName)", "  Node: \(nodeLine)", ""]

        lines.append("FLEET · \(node.nodes.filter(\.isOnline).count) of \(node.nodes.count) online")
        lines += table([["MAC", "ID", "STATE", "LINK", "CPU", "MEMORY", "SWAP", "LAST SEEN"]] + node.nodes.map { mac in
            let t = mac.telemetry
            let live = mac.isOnline
            return [
                mac.effectiveName + (mac.isLocal ? " (this Mac)" : ""),
                String(mac.id.prefix(8)),
                live ? "online" : "unavailable",
                mac.isLocal ? "LOCAL" : mac.linkType.badgeLabel,
                live ? "\(Int(t.cpuPercent.rounded()))%" : "-",
                live ? "\(gb(t.ramUsedGB)) of \(Int(t.ramTotalGB)) GB" : "-",
                live ? "\(gb(t.swapUsedGB)) GB" : "-",
                live ? "now" : mac.lastSeenLabel()
            ]
        })

        lines += [""] + roles()

        lines += ["", "HEALTH · \(node.fleetBanner.label)"]
        lines += table(node.nodes.map { mac in
            let summary = HealthEvaluator.evaluateNode(mac, rolePlan: node.rolePlan)
            return [summary.nodeName, summary.level.rawValue, summary.statusDetail]
        })

        lines += ["", "ALERTS · \(node.alerts.count)"]
        lines += node.alerts.isEmpty ? ["  None"] : table(node.alerts.map { [$0.severity.rawValue, $0.title, $0.detail] })
        return lines.joined(separator: "\n")
    }

    func roles() -> [String] {
        let plan = node.rolePlan
        let held = Dictionary(grouping: node.heldRoles, by: \.role.id)
        let header = "ROLES · \(plan.roles.count)" + (held.isEmpty ? "" : " · \(held.count) held by an unavailable Mac")
        guard !plan.roles.isEmpty else { return [header, "  None. Add one with opsdeckctl role define NAME."] }
        return [header] + table(plan.roles.map { role in
            let macs = plan.nodeIDs(for: role.id).map { id in
                node.nodes.first { $0.id == id }?.effectiveName ?? String(id.prefix(8))
            }
            let note = held[role.id] == nil ? "" : "HELD, can be planned onto an online Mac"
            return [role.name, role.roleClass.displayName, macs.isEmpty ? "not assigned" : macs.joined(separator: ", "), note]
        })
    }

    private var localName: String {
        node.nodes.first(where: \.isLocal)?.effectiveName ?? "This Mac"
    }

    private func gb(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    /// Pads columns to the same width. Two-column rows align across separate calls.
    private func table(_ rows: [[String]]) -> [String] {
        let columns = rows.map(\.count).max() ?? 0
        let widths = (0..<columns).map { column in
            rows.map { column < $0.count ? $0[column].count : 0 }.max() ?? 0
        }
        return rows.map { row in
            var line = " "
            for (column, cell) in row.enumerated() {
                let width = columns == 2 ? max(widths[column], 12) : widths[column]
                line += " " + (column == 0 ? "" : " ") + cell
                if column < row.count - 1 {
                    line += String(repeating: " ", count: width - cell.count)
                }
            }
            while line.last == " " { line.removeLast() }
            return line
        }
    }
}
