import Foundation
import OpsDeckCore
import OpsDeckRoles

public enum NodeHealthLevel: String, Codable, Sendable {
    case healthy = "HEALTHY"
    case watch = "WATCH"
    case degraded = "DEGRADED"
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
    public let heldRoleCount: Int

    public init(nodeID: String, nodeName: String, level: NodeHealthLevel, statusDetail: String, heldRoleCount: Int = 0) {
        self.nodeID = nodeID
        self.nodeName = nodeName
        self.level = level
        self.statusDetail = statusDetail
        self.heldRoleCount = heldRoleCount
    }
}

public enum HealthEvaluator {
    public static func evaluateNode(_ node: FleetNode, rolePlan: RolePlanSnapshot) -> NodeHealthSummary {
        if !node.isOnline {
            let held = rolePlan.roles(on: node.id).count
            return NodeHealthSummary(
                nodeID: node.id,
                nodeName: node.effectiveName,
                level: .unavailable,
                statusDetail: node.lastSeenLabel(),
                heldRoleCount: held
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
            if !node.isOnline {
                let held = rolePlan.roles(on: node.id)
                let id = "offline:\(node.id)"
                let roleNote = held.isEmpty ? "no roles held" : "\(held.count) \(held.count == 1 ? "role" : "roles") held"
                alerts.append(FleetAlert(
                    id: id,
                    severity: held.isEmpty ? .watch : .warning,
                    nodeID: node.id,
                    nodeName: node.effectiveName,
                    title: "\(node.effectiveName) unreachable · \(roleNote)",
                    detail: held.isEmpty
                        ? "Last seen \(node.lastSeenLabel()). App remains usable."
                        : "Last seen \(node.lastSeenLabel()). Held roles (\(held.map(\.name).joined(separator: ", "))) can be planned onto an online Mac.",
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

    public static func overallFleetBanner(nodes: [FleetNode], alerts: [FleetAlert]) -> (label: String, isHealthy: Bool) {
        let activeCritical = alerts.contains { !$0.acknowledged && ($0.severity == .critical) }
        if activeCritical {
            return ("FLEET ATTENTION", false)
        }
        let onlineCount = nodes.filter(\.isOnline).count
        if onlineCount == 0 {
            return ("FLEET OFFLINE", false)
        }
        return ("FLEET HEALTHY", true)
    }
}
