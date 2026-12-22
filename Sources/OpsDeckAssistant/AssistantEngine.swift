import Foundation
import Metal
import OpsDeckCore
import OpsDeckRoles
import OpsDeckHealth

/// What actually wrote a piece of Assistant text.
public enum AssistantTextSource: String, Codable, Sendable {
    case mlx
    case rules
}

public struct RolePlacementHint: Equatable, Identifiable, Sendable {
    public let id: String
    public let headline: String
    public let rationale: String
    public let suggestedAction: RolePlanAction?
    public let source: AssistantTextSource

    public init(
        id: String = UUID().uuidString,
        headline: String,
        rationale: String,
        suggestedAction: RolePlanAction?,
        source: AssistantTextSource = .rules
    ) {
        self.id = id
        self.headline = headline
        self.rationale = rationale
        self.suggestedAction = suggestedAction
        self.source = source
    }

    static let balancedID = "balanced"

    /// The model writes a complete sentence. Rule text is a headline plus its reason.
    public var sentence: String {
        source == .mlx ? rationale : "\(headline). \(rationale)"
    }
}

public struct AssistantGenerationStats: Equatable, Sendable {
    public let modelName: String
    public let tokenCount: Int
    public let seconds: Double

    public var tokensPerSecond: Double { seconds > 0 ? Double(tokenCount) / seconds : 0 }
}

public struct AssistantAdvisoryReport: Equatable, Sendable {
    public let metalDeviceName: String?
    public let hints: [RolePlacementHint]
    public let healthSummary: String
    public let summarySource: AssistantTextSource
    /// Present only when a model wrote at least one piece of this report.
    public let generation: AssistantGenerationStats?
    public let generatedAt: Date

    public init(
        metalDeviceName: String?,
        hints: [RolePlacementHint],
        healthSummary: String,
        summarySource: AssistantTextSource = .rules,
        generation: AssistantGenerationStats? = nil,
        generatedAt: Date = Date()
    ) {
        self.metalDeviceName = metalDeviceName
        self.hints = hints
        self.healthSummary = healthSummary
        self.summarySource = summarySource
        self.generation = generation
        self.generatedAt = generatedAt
    }

    private var sources: Set<AssistantTextSource> { Set(hints.map(\.source) + [summarySource]) }
    public var isAllMLX: Bool { sources == [.mlx] }
    public var isMixed: Bool { sources.count == 2 }
}

public final class OpsDeckAssistantEngine: @unchecked Sendable {
    public init() {}

    public func detectMetalDevice() -> String? {
        MTLCreateSystemDefaultDevice()?.name
    }

    /// Builds the placement plan and its built-in wording. Advisory only: it never changes state.
    public func generateAdvisory(
        nodes: [FleetNode],
        rolePlan: RolePlanSnapshot,
        alerts: [FleetAlert]
    ) -> AssistantAdvisoryReport {
        let onlineNodes = nodes.filter(\.isOnline)
        let offlineNodes = nodes.filter { !$0.isOnline }
        let heldItems = rolePlan.heldOnlyOffline(in: nodes)
        let bestTarget = Self.bestOnlineCandidate(from: nodes, rolePlan: rolePlan)

        var hints: [RolePlacementHint] = []

        // 1. Prioritize roles that only an unavailable Mac holds
        if let bestTarget {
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
        if let bestTarget {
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
            } else if onlineNodes.isEmpty {
                hints.append(RolePlacementHint(
                    id: "no-online-mac",
                    headline: "No Mac is online",
                    rationale: "Roles can be planned again once a Mac is online.",
                    suggestedAction: nil
                ))
            } else {
                let count = rolePlan.roles.count
                hints.append(RolePlacementHint(
                    id: RolePlacementHint.balancedID,
                    headline: "No role moves suggested",
                    rationale: count == 1 ? "The 1 fleet role is on an online Mac." : "All \(count) fleet roles are on an online Mac.",
                    suggestedAction: nil
                ))
            }
        }

        let summary = buildHealthSummary(
            nodes: nodes,
            onlineNodes: onlineNodes,
            offlineNodes: offlineNodes,
            rolePlan: rolePlan,
            heldItems: heldItems,
            alerts: alerts,
            bestTarget: bestTarget
        )

        return AssistantAdvisoryReport(metalDeviceName: detectMetalDevice(), hints: hints, healthSummary: summary)
    }

    /// Rewrites a rules report with text generated on device. Text that fails its fact check keeps the
    /// built-in wording. Throws when the model cannot run or none of its text is usable.
    public func writeWithModel(
        _ model: LocalMLXModel,
        report: AssistantAdvisoryReport,
        nodes: [FleetNode],
        rolePlan: RolePlanSnapshot,
        runtime: any AssistantTextRuntime
    ) async throws -> AssistantAdvisoryReport {
        let hintPrompts = report.hints.prefix(AdvisoryPrompts.maximumHints).map {
            AdvisoryPrompts.hint($0, nodes: nodes, rolePlan: rolePlan)
        }
        let summaryPrompts = AdvisoryPrompts.summary(nodes: nodes, rolePlan: rolePlan)

        return try await runtime.withModel(model) { write in
            var tokens = 0
            var seconds = 0.0
            var lastProblem = "no text"

            func sentence(_ item: AdvisoryPrompt) async throws -> String? {
                for attempt in 0..<Self.maximumAttempts {
                    let result = try await write(item.prompt, UInt64(attempt))
                    tokens += result.tokenCount
                    seconds += result.seconds
                    let text = AdvisoryPrompt.clean(result.text)
                    guard let problem = item.check(text) else { return text }
                    lastProblem = problem
                }
                return nil
            }

            var hints = report.hints
            for (index, prompt) in hintPrompts.enumerated() {
                guard let prompt, let text = try await sentence(prompt) else { continue }
                let hint = hints[index]
                hints[index] = RolePlacementHint(
                    id: hint.id, headline: hint.headline, rationale: text, suggestedAction: hint.suggestedAction, source: .mlx
                )
            }

            var summary: [String] = []
            for prompt in summaryPrompts {
                guard let text = try await sentence(prompt) else { break }
                summary.append(text)
            }
            let summaryIsComplete = summary.count == summaryPrompts.count
            guard summaryIsComplete || hints.contains(where: { $0.source == .mlx }) else {
                throw AssistantGenerationError.ungroundedText(lastProblem)
            }
            return AssistantAdvisoryReport(
                metalDeviceName: report.metalDeviceName,
                hints: hints,
                healthSummary: summaryIsComplete ? summary.joined(separator: " ") : report.healthSummary,
                summarySource: summaryIsComplete ? .mlx : .rules,
                generation: AssistantGenerationStats(modelName: model.name, tokenCount: tokens, seconds: seconds)
            )
        }
    }

    private static let maximumAttempts = 4

    static func bestOnlineCandidate(from nodes: [FleetNode], rolePlan: RolePlanSnapshot) -> FleetNode? {
        nodes.filter(\.isOnline).max { a, b in
            let scoreA = candidateScore(a, roleCount: rolePlan.roles(on: a.id).count)
            let scoreB = candidateScore(b, roleCount: rolePlan.roles(on: b.id).count)
            return scoreA < scoreB
        }
    }

    private static func candidateScore(_ node: FleetNode, roleCount: Int) -> Double {
        let ramScore = node.telemetry.ramFreeGB * 1.2
        let linkBonus: Double = node.linkType == .thunderbolt ? 15 : (node.linkType == .ethernet ? 8 : 0)
        let swapPenalty = node.telemetry.swapUsedGB * 20
        let rolePenalty = Double(roleCount) * 4
        return ramScore + linkBonus - swapPenalty - rolePenalty
    }

    private static func nameList(_ names: [String]) -> String {
        guard names.count > 3 else { return names.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))) }
        return names.prefix(2).joined(separator: ", ") + " and \(names.count - 2) others"
    }

    private func buildHealthSummary(
        nodes: [FleetNode],
        onlineNodes: [FleetNode],
        offlineNodes: [FleetNode],
        rolePlan: RolePlanSnapshot,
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
        if let offline = offlineNodes.first(where: { node in heldItems.contains { $0.offlineNodeID == node.id } }) ?? offlineNodes.first {
            let offlineHeld = heldItems.filter { $0.offlineNodeID == offline.id }
            let intro = "\(online) of \(total) Macs online. \(offline.effectiveName) has been unavailable for \(offline.lastSeenLabel().replacingOccurrences(of: " ago", with: ""))"
            if !offlineHeld.isEmpty, let target = bestTarget {
                let isOne = offlineHeld.count == 1
                return "\(intro); its \(Self.nameList(offlineHeld.map(\.role.name))) \(isOne ? "role is" : "roles are") held and can be planned onto \(target.effectiveName)."
            }
            let copies = rolePlan.roles(on: offline.id).map(\.name)
            if !copies.isEmpty, offlineHeld.isEmpty {
                return "\(intro); its \(Self.nameList(copies)) \(copies.count == 1 ? "role is" : "roles are") also on an online Mac."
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
