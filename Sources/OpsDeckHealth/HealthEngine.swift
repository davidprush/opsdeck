import Foundation
import OpsDeckCore
import OpsDeckRoles

public enum NodeHealthLevel: String, Codable, Sendable {
    case healthy = "HEALTHY"
    case watch = "WATCH"
    case degraded = "DEGRADED"
    case checking = "CHECKING"
    case unavailable = "UNAVAILABLE"
}

public enum AlertSeverity: String, Codable, CaseIterable, Identifiable, Sendable {
    case info = "INFO"
    case watch = "WATCH"
    case warning = "WARNING"
    case critical = "CRITICAL"

    public var id: String { rawValue }
}

public struct FleetAlert: Equatable, Identifiable, Sendable {
    public let id: String
    public let severity: AlertSeverity
    public let nodeID: String
    public let nodeName: String
    public let title: String
    public let detail: String
    public var acknowledged: Bool
    public let timestamp: Date

    public init(
        id: String,
        severity: AlertSeverity,
        nodeID: String,
        nodeName: String,
        title: String,
        detail: String,
        acknowledged: Bool = false,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.severity = severity
        self.nodeID = nodeID
        self.nodeName = nodeName
        self.title = title
        self.detail = detail
        self.acknowledged = acknowledged
        self.timestamp = timestamp
    }
}

public struct NodeHealthSummary: Equatable, Identifiable, Sendable {
    public var id: String { nodeID }
    public let nodeID: String
    public let nodeName: String
    public let level: NodeHealthLevel
    public let statusDetail: String

    public init(nodeID: String, nodeName: String, level: NodeHealthLevel, statusDetail: String) {
        self.nodeID = nodeID
        self.nodeName = nodeName
        self.level = level
        self.statusDetail = statusDetail
    }
}

public enum HealthEvaluator {
    public static func evaluateNode(_ node: FleetNode, rolePlan: RolePlanSnapshot) -> NodeHealthSummary {
        if node.isChecking {
            return NodeHealthSummary(
                nodeID: node.id,
                nodeName: node.effectiveName,
                level: .checking,
                statusDetail: "Checking…"
            )
        }
        if !node.isOnline {
            return NodeHealthSummary(
                nodeID: node.id,
                nodeName: node.effectiveName,
                level: .unavailable,
                statusDetail: node.lastSeenLabel()
            )
        }
        let t = node.telemetry
        if t.thermal == .critical || t.swapUsedGB >= 1.5 || t.ramUsageRatio >= 0.94 {
            return NodeHealthSummary(
                nodeID: node.id,
                nodeName: node.effectiveName,
                level: .degraded,
                statusDetail: t.uptimeFormatted
            )
        }
        if t.thermal == .serious || t.swapUsedGB >= 0.15 || t.ramUsageRatio >= 0.85 || t.cpuPercent >= 88 {
            return NodeHealthSummary(
                nodeID: node.id,
                nodeName: node.effectiveName,
                level: .watch,
                statusDetail: t.uptimeFormatted
            )
        }
        return NodeHealthSummary(
            nodeID: node.id,
            nodeName: node.effectiveName,
            level: .healthy,
            statusDetail: t.uptimeFormatted
        )
    }

    public static func evaluateFleetAlerts(
        nodes: [FleetNode],
        rolePlan: RolePlanSnapshot,
        acknowledgedIDs: Set<String> = []
    ) -> [FleetAlert] {
        var alerts: [FleetAlert] = []
        for node in nodes {
            if node.isChecking {
                continue
            }
            if !node.isOnline {
                let held = rolePlan.heldOnlyOffline(on: node.id, in: nodes)
                let id = "offline:\(node.id)"
                let roleNote = held.isEmpty ? "no roles held" : "\(held.count) \(held.count == 1 ? "role" : "roles") held"
                alerts.append(FleetAlert(
                    id: id,
                    severity: held.isEmpty ? .watch : .warning,
                    nodeID: node.id,
                    nodeName: node.effectiveName,
                    title: "\(node.effectiveName) unreachable · \(roleNote)",
                    detail: "Last seen \(node.lastSeenLabel()). \(rolePlan.offlineRolesNote(on: node.id, in: nodes) ?? "App remains usable.")",
                    acknowledged: acknowledgedIDs.contains(id),
                    timestamp: node.lastSeen
                ))
                continue
            }

            let t = node.telemetry
            if t.swapUsedGB >= 0.15 {
                let id = "swap:\(node.id)"
                let sev: AlertSeverity = t.swapUsedGB >= 1.5 ? .critical : .watch
                let formatted = String(format: "%.1f GB", t.swapUsedGB)
                alerts.append(FleetAlert(
                    id: id,
                    severity: sev,
                    nodeID: node.id,
                    nodeName: node.effectiveName,
                    title: "\(node.effectiveName) swap \(formatted) · \(sev == .critical ? "high" : "watch")",
                    detail: "Memory pressure check: RAM \(Int(t.ramUsedGB.rounded())) / \(Int(t.ramTotalGB.rounded())) GB, swap \(formatted).",
                    acknowledged: acknowledgedIDs.contains(id),
                    timestamp: t.sampledAt
                ))
            }

            if t.thermal == .serious || t.thermal == .critical {
                let id = "thermal:\(node.id)"
                alerts.append(FleetAlert(
                    id: id,
                    severity: t.thermal == .critical ? .critical : .warning,
                    nodeID: node.id,
                    nodeName: node.effectiveName,
                    title: "\(node.effectiveName) thermal \(t.thermal.label.lowercased())",
                    detail: "macOS reports \(t.thermal.label) thermal state. Consider planning heavy roles to a cooler Mac.",
                    acknowledged: acknowledgedIDs.contains(id),
                    timestamp: t.sampledAt
                ))
            }

            if t.ramUsageRatio >= 0.88 {
                let id = "ram:\(node.id)"
                alerts.append(FleetAlert(
                    id: id,
                    severity: t.ramUsageRatio >= 0.94 ? .critical : .warning,
                    nodeID: node.id,
                    nodeName: node.effectiveName,
                    title: "\(node.effectiveName) RAM \(Int((t.ramUsageRatio * 100).rounded()))% used",
                    detail: "\(Int(t.ramFreeGB.rounded())) GB unified memory free.",
                    acknowledged: acknowledgedIDs.contains(id),
                    timestamp: t.sampledAt
                ))
            }

            for vol in t.volumes where vol.usedPercent >= 90 {
                let id = "disk:\(node.id):\(vol.mountPath)"
                alerts.append(FleetAlert(
                    id: id,
                    severity: vol.usedPercent >= 96 ? .critical : .warning,
                    nodeID: node.id,
                    nodeName: node.effectiveName,
                    title: "\(node.effectiveName) volume \(vol.name) \(Int(vol.usedPercent.rounded()))% full",
                    detail: String(format: "%.1f GB available of %.0f GB.", vol.availableGB, vol.totalGB),
                    acknowledged: acknowledgedIDs.contains(id),
                    timestamp: t.sampledAt
                ))
            }
        }
        return alerts
    }

    /// Counts each Mac once, under its worst current state. Acknowledging an alert silences it but does
    /// not change the state of the Mac, so it does not change the banner.
    public static func overallFleetBanner(nodes: [FleetNode], rolePlan: RolePlanSnapshot, alerts: [FleetAlert]) -> FleetBanner {
        guard nodes.contains(where: \.isOnline) else { return FleetBanner(label: "FLEET OFFLINE", level: .critical) }

        var counts: [(name: String, count: Int)] = [("CRITICAL", 0), ("WARNING", 0), ("WATCH", 0), ("UNAVAILABLE", 0)]
        for node in nodes {
            let level = evaluateNode(node, rolePlan: rolePlan).level
            let severities = Set(alerts.filter { $0.nodeID == node.id }.map(\.severity))
            if level == .unavailable {
                counts[3].count += 1
            } else if level == .degraded || severities.contains(.critical) {
                counts[0].count += 1
            } else if severities.contains(.warning) {
                counts[1].count += 1
            } else if level == .watch || severities.contains(.watch) {
                counts[2].count += 1
            }
        }
        let active = counts.filter { $0.count > 0 }
        guard !active.isEmpty else { return FleetBanner(label: "FLEET HEALTHY", level: .healthy) }
        return FleetBanner(
            label: "FLEET: " + active.map { "\($0.count) \($0.name)" }.joined(separator: " · "),
            level: counts[0].count > 0 ? .critical : .attention
        )
    }
}

public struct FleetBanner: Equatable, Sendable {
    public enum Level: Equatable, Sendable {
        case healthy
        case attention
        case critical
    }

    public let label: String
    public let level: Level
}

/// One thing the evaluator checks, for display. Keep the limits in step with evaluateFleetAlerts.
public struct HealthCheck: Identifiable, Equatable, Sendable {
    /// Prefix of the alert ids this check raises.
    public let id: String
    public let name: String
    public let rule: String

    public static let all: [HealthCheck] = [
        HealthCheck(id: "offline", name: "Reachability", rule: "Watch when a Mac is unreachable, warning when only it has a role"),
        HealthCheck(id: "swap", name: "Swap", rule: "Watch from 0.15 GB used, critical from 1.5 GB"),
        HealthCheck(id: "ram", name: "Memory", rule: "Warning from 88% used, critical from 94%"),
        HealthCheck(id: "thermal", name: "Thermal", rule: "Warning at serious, critical at critical"),
        HealthCheck(id: "disk", name: "Storage", rule: "Warning from 90% full, critical from 96%")
    ]

    public func alerts(in alerts: [FleetAlert]) -> [FleetAlert] {
        alerts.filter { $0.id.hasPrefix(id + ":") }
    }
}
