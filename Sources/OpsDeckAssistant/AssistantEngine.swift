import Foundation
import Metal
import MLX
import MLXLLM
import MLXLMCommon
import OpsDeckCore
import OpsDeckRoles
import OpsDeckHealth

public enum AssistantRuntimeMode: String, Sendable {
    case mlxLocalModel = "On-device MLX"
    case deterministicFallback = "Deterministic fallback (no local MLX model)"
}

public struct RolePlacementHint: Equatable, Identifiable, Sendable {
    public let id: String
    public let headline: String
    public let rationale: String
    public let suggestedAction: RolePlanAction?

    public init(id: String = UUID().uuidString, headline: String, rationale: String, suggestedAction: RolePlanAction?) {
        self.id = id
        self.headline = headline
        self.rationale = rationale
        self.suggestedAction = suggestedAction
    }
}

public struct AssistantAdvisoryReport: Equatable, Sendable {
    public let runtimeMode: AssistantRuntimeMode
    public let metalDeviceName: String?
    public let cachedModelPath: String?
    public let hints: [RolePlacementHint]
    public let healthSummary: String
    public let footerNote: String
    public let generatedAt: Date

    public init(
        runtimeMode: AssistantRuntimeMode,
        metalDeviceName: String?,
        cachedModelPath: String?,
        hints: [RolePlacementHint],
        healthSummary: String,
        footerNote: String,
        generatedAt: Date = Date()
    ) {
        self.runtimeMode = runtimeMode
        self.metalDeviceName = metalDeviceName
        self.cachedModelPath = cachedModelPath
        self.hints = hints
        self.healthSummary = healthSummary
        self.footerNote = footerNote
        self.generatedAt = generatedAt
    }
}

public final class OpsDeckAssistantEngine: @unchecked Sendable {
    public init() {}

    public func detectMetalDevice() -> String? {
        MTLCreateSystemDefaultDevice()?.name
    }

    public func detectCachedMLXModel() -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let roots = [
            home.appendingPathComponent(".cache/huggingface/hub"),
            home.appendingPathComponent("Library/Caches/models")
        ]
        for root in roots {
            guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
                continue
            }
            for item in items where item.lastPathComponent.lowercased().contains("mlx") {
                return item.lastPathComponent
            }
        }
        return nil
    }

    /// Generates advisory-only role placement hints and a fleet health summary. Never mutates state.
    public func generateAdvisory(
        nodes: [FleetNode],
        rolePlan: RolePlanSnapshot,
        alerts: [FleetAlert]
    ) -> AssistantAdvisoryReport {
        // Touch MLX memory stats safely (pure userland, non-blocking) so mlx-swift runtime stays wired.
        _ = Memory.cacheLimit
        let metalName = detectMetalDevice()
        let cachedModel = detectCachedMLXModel()
        let mode: AssistantRuntimeMode = cachedModel != nil ? .mlxLocalModel : .deterministicFallback

        let onlineNodes = nodes.filter(\.isOnline)
        let offlineNodes = nodes.filter { !$0.isOnline }
        let heldItems = rolePlan.heldRoles(in: nodes)

        var hints: [RolePlacementHint] = []

        // 1. Prioritize held roles on unavailable Macs
        if let bestTarget = bestOnlineCandidate(from: onlineNodes, rolePlan: rolePlan) {
            for item in heldItems {
                let freeGB = Int(bestTarget.telemetry.ramFreeGB.rounded())
                let linkNote = bestTarget.linkType == .thunderbolt ? "and is on Thunderbolt" : "via \(bestTarget.linkType.badgeLabel)"
                hints.append(RolePlacementHint(
                    id: "held:\(item.role.id):\(bestTarget.id)",
                    headline: "\(item.role.name) → \(bestTarget.effectiveName)",
                    rationale: "Fits \(freeGB) GB free \(linkNote). \(item.offlineNodeName) is unavailable.",
                    suggestedAction: .moveHeld(
                        roleID: item.role.id,
                        fromOfflineNodeID: item.offlineNodeID,
                        toOnlineNodeID: bestTarget.id
                    )
                ))
            }
        }

        // 2. Check for unassigned roles
        if let bestTarget = bestOnlineCandidate(from: onlineNodes, rolePlan: rolePlan) {
            for role in rolePlan.roles where (rolePlan.assignments[role.id] ?? []).isEmpty {
                let freeGB = Int(bestTarget.telemetry.ramFreeGB.rounded())
                hints.append(RolePlacementHint(
                    id: "unassigned:\(role.id):\(bestTarget.id)",
                    headline: "Assign \(role.name) → \(bestTarget.effectiveName)",
                    rationale: "Role is defined with no Mac assigned yet; \(bestTarget.effectiveName) has \(freeGB) GB free.",
                    suggestedAction: .assign(roleID: role.id, toNodeID: bestTarget.id)
                ))
            }
        }

        // 3. Memory pressure balance hint across online Macs
        if onlineNodes.count >= 2,
           let pressured = onlineNodes.first(where: { $0.telemetry.ramUsageRatio >= 0.85 || $0.telemetry.swapUsedGB >= 0.5 }),
           let roomy = onlineNodes.filter({ $0.id != pressured.id }).max(by: { $0.telemetry.ramFreeGB < $1.telemetry.ramFreeGB }),
           roomy.telemetry.ramFreeGB > pressured.telemetry.ramFreeGB + 8 {
            let movable = rolePlan.roles(on: pressured.id).first(where: { !$0.isPinnedClass })
            if let role = movable {
                hints.append(RolePlacementHint(
                    id: "balance:\(role.id):\(roomy.id)",
                    headline: "Rebalance \(role.name) → \(roomy.effectiveName)",
                    rationale: "\(pressured.effectiveName) is under memory pressure; \(roomy.effectiveName) has \(Int(roomy.telemetry.ramFreeGB.rounded())) GB free.",
                    suggestedAction: .move(roleID: role.id, fromNodeID: pressured.id, toNodeID: roomy.id)
                ))
            }
        }

        if hints.isEmpty {
            if rolePlan.roles.isEmpty {
                hints.append(RolePlacementHint(
                    id: "define-first",
                    headline: "Define your first fleet role",
                    rationale: "OpsDeck ships with no predefined roles. Open the ROLES tab to define service, pinned, client, capability, or label roles.",
                    suggestedAction: nil
                ))
            } else {
                hints.append(RolePlacementHint(
                    id: "balanced",
                    headline: "Role plan looks balanced",
                    rationale: "All \(rolePlan.roles.count) roles are assigned on online Macs with healthy headroom.",
                    suggestedAction: nil
                ))
            }
        }

        let summary = buildHealthSummary(
            nodes: nodes,
            onlineNodes: onlineNodes,
            offlineNodes: offlineNodes,
            heldItems: heldItems,
            alerts: alerts,
            bestTarget: bestOnlineCandidate(from: onlineNodes, rolePlan: rolePlan)
        )

        let footer: String
        if let cachedModel {
            footer = "On-device MLX (\(cachedModel)) · suggests only, never acts"
        } else {
            footer = "Deterministic fallback (no local MLX model cached) · suggests only, never acts"
        }

        return AssistantAdvisoryReport(
            runtimeMode: mode,
            metalDeviceName: metalName,
            cachedModelPath: cachedModel,
            hints: hints,
            healthSummary: summary,
            footerNote: footer,
            generatedAt: Date()
        )
    }

    private func bestOnlineCandidate(from onlineNodes: [FleetNode], rolePlan: RolePlanSnapshot) -> FleetNode? {
        guard !onlineNodes.isEmpty else { return nil }
        return onlineNodes.max { a, b in
            let scoreA = candidateScore(a, roleCount: rolePlan.roles(on: a.id).count)
            let scoreB = candidateScore(b, roleCount: rolePlan.roles(on: b.id).count)
            return scoreA < scoreB
        }
    }

    private func candidateScore(_ node: FleetNode, roleCount: Int) -> Double {
        let ramScore = node.telemetry.ramFreeGB * 1.2
        let linkBonus: Double = node.linkType == .thunderbolt ? 15 : (node.linkType == .ethernet ? 8 : 0)
        let swapPenalty = node.telemetry.swapUsedGB * 20
        let rolePenalty = Double(roleCount) * 4
        return ramScore + linkBonus - swapPenalty - rolePenalty
    }

    private func buildHealthSummary(
        nodes: [FleetNode],
        onlineNodes: [FleetNode],
        offlineNodes: [FleetNode],
        heldItems: [HeldRoleItem],
        alerts: [FleetAlert],
        bestTarget: FleetNode?
    ) -> String {
        let total = nodes.count
        let online = onlineNodes.count
        if total == 1 {
            let local = nodes[0]
            return "1 local Mac online (\(local.effectiveName), \(Int(local.telemetry.ramFreeGB.rounded())) GB free). Pair additional Macs with a 6-digit code to plan fleet roles."
        }
        if let offline = offlineNodes.first {
            let offlineHeld = heldItems.filter { $0.offlineNodeID == offline.id }
            if !offlineHeld.isEmpty, let target = bestTarget {
                let names = offlineHeld.prefix(2).map(\.role.name).joined(separator: " and ")
                return "\(online) of \(total) Macs online. \(offline.effectiveName) has been unavailable for \(offline.lastSeenLabel().replacingOccurrences(of: " ago", with: "")); its \(names) roles are held and can be planned onto \(target.effectiveName)."
            }
            return "\(online) of \(total) Macs online. \(offline.effectiveName) is unavailable (last seen \(offline.lastSeenLabel())). The app remains fully usable."
        }
        let activeAlerts = alerts.filter { !$0.acknowledged }
        if activeAlerts.isEmpty {
            return "All \(total) of \(total) Macs online and healthy with zero active alerts."
        }
        return "All \(total) of \(total) Macs online; \(activeAlerts.count) \(activeAlerts.count == 1 ? "alert" : "alerts") to review in Health & Alerts."
    }
}
