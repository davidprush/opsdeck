import Foundation
import OpsDeckCore
import OpsDeckRoles
import OpsDeckHealth

/// One sentence for the model to write, with the check its answer has to pass before it is shown.
struct AdvisoryPrompt: Sendable {
    let prompt: AssistantPrompt
    let check: @Sendable (String) -> String?

    /// Removes prompt echoes and keeps the first sentence.
    static func clean(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("Mac: ") { text.removeFirst(5) }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“” "))
        if let end = text.range(of: ". ") { text = String(text[..<end.lowerBound]) + "." }
        return text
    }
}

/// Small models are unreliable at choosing between Macs, so OpsDeck's planner chooses the placement
/// and supplies the facts. The model writes the wording, and each sentence is checked against the facts.
enum AdvisoryPrompts {
    static let maximumHints = 6
    static let maximumSummaryMacs = 4
    private static let maximumLength = 190
    private static let exampleNames = ["Desk Mac", "Field Mac", "Lab Mac", "Tower Mac", "Print server", "Build runner", "Photo library", "PRINTERS"]
    private static let speculation = ["risk", "failure", "significant", "crash", "unresponsive", "may ", "might", "could"]
    /// Wording that overstates a held role. The roles stay in the plan until someone moves them.
    private static let overstatements = ["waiting", "new mac", "new home"]

    // MARK: Hints

    static func hint(_ hint: RolePlacementHint, nodes: [FleetNode], rolePlan: RolePlanSnapshot) -> AdvisoryPrompt? {
        func role(_ id: String) -> String { oneLine(rolePlan.roles.first { $0.id == id }?.name ?? id) }
        func node(_ id: String) -> FleetNode? { nodes.first { $0.id == id } }

        switch hint.suggestedAction {
        case .moveHeld(let roleID, let sourceID, let targetID):
            guard let source = node(sourceID), let target = node(targetID) else { return nil }
            return placement(role: role(roleID), source: source, sourceNote: "which is unavailable", target: target, nodes: nodes)
        case .move(let roleID, let sourceID, let targetID):
            guard let source = node(sourceID), let target = node(targetID) else { return nil }
            return placement(role: role(roleID), source: source, sourceNote: "which is low on memory", target: target, nodes: nodes)
        case .assign(let roleID, let targetID):
            guard let target = node(targetID) else { return nil }
            return placement(role: role(roleID), source: nil, sourceNote: "", target: target, nodes: nodes)
        case nil:
            if rolePlan.roles.isEmpty { return firstRole() }
            return hint.id == RolePlacementHint.balancedID ? noMoves(roleCount: rolePlan.roles.count) : nil
        default:
            return nil
        }
    }

    private static func placement(role: String, source: FleetNode?, sourceNote: String, target: FleetNode, nodes: [FleetNode]) -> AdvisoryPrompt {
        let targetName = oneLine(target.effectiveName)
        let sourceName = source.map { oneLine($0.effectiveName) }
        let from = sourceName.map { "\($0), \(sourceNote)" } ?? "not assigned yet"
        let facts = """
        Role: \(role)
        From: \(from)
        To: \(targetName)
        Why: \(targetName) is online with \(Int(target.telemetry.ramFreeGB.rounded())) GB memory free
        """
        let examples: [AssistantPrompt.Example] = source == nil
            ? [
                .init(user: "Role: Build runner\nFrom: not assigned yet\nTo: Tower Mac\nWhy: Tower Mac is online with 72 GB memory free",
                      answer: "Assign Build runner to Tower Mac, since it is online with 72 GB of memory free.")
            ]
            : [
                .init(user: "Role: Print server\nFrom: Lab Mac, which is unavailable\nTo: Desk Mac\nWhy: Desk Mac is online with 40 GB memory free",
                      answer: "Move Print server from Lab Mac to Desk Mac, which is online with 40 GB of memory free."),
                .init(user: "Role: Photo library\nFrom: Field Mac, which is low on memory\nTo: Tower Mac\nWhy: Tower Mac is online with 21 GB memory free",
                      answer: "Move Photo library from Field Mac to Tower Mac, which is online with 21 GB of memory free.")
            ]
        let names = nodes.map { oneLine($0.effectiveName) }
        return AdvisoryPrompt(
            prompt: AssistantPrompt(
                system: "You write one short sentence suggesting a role move for a fleet of Macs. State the facts given and nothing else.",
                examples: examples, user: facts
            ),
            check: { text in
                if let problem = commonProblem(text, facts: facts, names: names) { return problem }
                guard text.contains(role) else { return "role not named" }
                guard text.contains("to \(targetName)") || text.contains("on \(targetName)") else { return "target Mac not named" }
                if let sourceName, !targetName.hasPrefix(sourceName),
                   text.contains("to \(sourceName)") || text.contains("on \(sourceName)") || text.contains("\(sourceName) is online") {
                    return "source Mac named as the target"
                }
                if text.contains("\(targetName) is unavailable") { return "target Mac called unavailable" }
                return nil
            }
        )
    }

    private static let overviewSystem = "You write one short, friendly sentence for a Mac fleet app. State the facts given and nothing else."

    private static func firstRole() -> AdvisoryPrompt {
        let facts = "Fleet roles defined: none\nWhere to define one: the ROLES tab"
        return AdvisoryPrompt(
            prompt: AssistantPrompt(
                system: overviewSystem,
                examples: [.init(user: "Printers added: none\nWhere to add one: the PRINTERS tab",
                                 answer: "No printers are added yet, so open the PRINTERS tab to add your first one.")],
                user: facts
            ),
            check: { text in
                if let problem = commonProblem(text, facts: facts, names: []) { return problem }
                return text.contains("ROLES tab") ? nil : "ROLES tab not named"
            }
        )
    }

    private static func noMoves(roleCount: Int) -> AdvisoryPrompt {
        let facts = "Fleet roles on an online Mac: \(roleCount) of \(roleCount)\nRole moves to suggest: none"
        return AdvisoryPrompt(
            prompt: AssistantPrompt(
                system: overviewSystem,
                examples: [
                    .init(user: "Printers on a working network: 4 of 4\nPrinter repairs to suggest: none",
                          answer: "4 of 4 printers are on a working network, so no printer repairs are suggested."),
                    .init(user: "Printers on a working network: 1 of 1\nPrinter repairs to suggest: none",
                          answer: "1 of 1 printer is on a working network, so no printer repairs are suggested.")
                ],
                user: facts
            ),
            check: { text in
                if let problem = commonProblem(text, facts: facts, names: []) { return problem }
                let lower = text.lowercased()
                guard lower.contains("\(roleCount) of \(roleCount)"), lower.contains("role"), lower.contains("online") else { return "role status not stated" }
                if lower.contains("printer") || lower.contains("not on") || lower.contains("offline") { return "wrong role status" }
                return lower.contains("no role moves") || lower.contains("no moves") ? nil : "moves not ruled out"
            }
        )
    }

    // MARK: Health summary

    /// One sentence for the fleet, then one for each Mac that needs attention.
    static func summary(nodes: [FleetNode], rolePlan: RolePlanSnapshot) -> [AdvisoryPrompt] {
        let levels = nodes.map { ($0, HealthEvaluator.evaluateNode($0, rolePlan: rolePlan).level) }
        let order: [NodeHealthLevel] = [.unavailable, .degraded, .watch]
        let attention = order.flatMap { level in levels.filter { $0.1 == level } }.prefix(maximumSummaryMacs)
        let healthy = levels.filter { $0.1 == .healthy }.map { oneLine($0.0.effectiveName) }
        let names = nodes.map { oneLine($0.effectiveName) }
        let heldOnlyOffline = rolePlan.heldOnlyOffline(in: nodes)
        let target = OpsDeckAssistantEngine.bestOnlineCandidate(from: nodes, rolePlan: rolePlan).map { oneLine($0.effectiveName) }
        return [overview(online: nodes.filter(\.isOnline).count, total: nodes.count, healthy: healthy, names: names)]
            + attention.map { node, level in
                level == .unavailable
                    ? unavailable(
                        node,
                        roles: rolePlan.roles(on: node.id).map { oneLine($0.name) },
                        movable: heldOnlyOffline.filter { $0.offlineNodeID == node.id }.map { oneLine($0.role.name) },
                        target: target, names: names
                    )
                    : pressure(node, level: level, names: names)
            }
    }

    private static let summarySystem = "You write a short health summary for a fleet of Macs. State the facts given and nothing else."

    private static func overview(online: Int, total: Int, healthy: [String], names: [String]) -> AdvisoryPrompt {
        let facts = "Macs online: \(online) of \(total)\nHealthy: \(healthy.isEmpty ? "none" : healthy.joined(separator: ", "))"
        let examples: [AssistantPrompt.Example]
        if healthy.isEmpty {
            examples = [
                .init(user: "Macs online: 1 of 4\nHealthy: none", answer: "1 of 4 Macs is online, but none is fully healthy."),
                .init(user: "Macs online: 1 of 1\nHealthy: none", answer: "1 of 1 Mac is online, but it is not fully healthy.")
            ]
        } else {
            examples = [
                .init(user: "Macs online: 1 of 1\nHealthy: Tower Mac", answer: "1 of 1 Mac is online, and Tower Mac is healthy."),
                .init(user: "Macs online: 3 of 4\nHealthy: Desk Mac, Tower Mac", answer: "3 of 4 Macs are online, and Desk Mac and Tower Mac are healthy.")
            ]
        }
        return AdvisoryPrompt(
            prompt: AssistantPrompt(system: summarySystem, examples: examples, user: facts),
            check: { text in
                if let problem = commonProblem(text, facts: facts, names: names) { return problem }
                guard text.contains("\(online) of \(total)") else { return "online count not stated" }
                if healthy.isEmpty {
                    return text.contains("not ") || text.contains("none") ? nil : "health not stated"
                }
                guard text.contains("healthy"), !text.contains("not ") else { return "health not stated" }
                let allNamed = healthy.allSatisfy { text.contains($0) }
                return allNamed || healthy.count == total ? nil : "healthy Macs not named"
            }
        )
    }

    /// `movable` lists the roles that no online Mac has. The rest are copies, and are never offered for a move.
    private static func unavailable(_ node: FleetNode, roles: [String], movable: [String], target: String?, names: [String]) -> AdvisoryPrompt {
        let name = oneLine(node.effectiveName)
        let status = "Mac: \(name)\nStatus: unavailable\n"
        let named = movable.isEmpty ? roles : movable
        let isOne = named.count == 1
        let exampleRoles = isOne ? "Print server" : "Print server, Build runner"
        let exampleSubject = isOne ? "its role Print server is" : "its roles Print server and Build runner are"
        let exampleStatus = "Mac: Lab Mac\nStatus: unavailable\n"
        let facts: String
        let example: AssistantPrompt.Example
        let required: [String]
        if named.isEmpty {
            facts = status + "Roles held: none"
            example = .init(user: "Mac: Tower Mac\nStatus: unavailable\nRoles held: none", answer: "Tower Mac is unavailable, but it holds no roles.")
            required = ["no roles"]
        } else if movable.isEmpty {
            facts = status + "Roles also on an online Mac: \(named.joined(separator: ", "))"
            example = .init(user: exampleStatus + "Roles also on an online Mac: \(exampleRoles)",
                            answer: "Lab Mac is unavailable, but \(exampleSubject) also on an online Mac.")
            required = named + ["also on an online Mac"]
        } else if let target {
            facts = status + "Roles held: \(named.joined(separator: ", "))\nCan be planned onto: \(target)"
            example = .init(user: exampleStatus + "Roles held: \(exampleRoles)\nCan be planned onto: Tower Mac",
                            answer: "Lab Mac is unavailable, and \(exampleSubject) held and can be planned onto Tower Mac.")
            required = named + ["held", "can be planned onto \(target)"]
        } else {
            facts = status + "Roles held: \(named.joined(separator: ", "))"
            example = .init(user: exampleStatus + "Roles held: \(exampleRoles)", answer: "Lab Mac is unavailable, and \(exampleSubject) held.")
            required = named + ["held"]
        }
        return AdvisoryPrompt(
            prompt: AssistantPrompt(system: summarySystem, examples: [example], user: facts),
            check: { text in
                if let problem = commonProblem(text, facts: facts, names: names) { return problem }
                guard text.contains("\(name) is unavailable") else { return "unavailable Mac not named" }
                if !named.isEmpty, text.contains("no roles") { return "held roles denied" }
                if movable.isEmpty, text.contains("planned") || text.lowercased().contains("move") { return "a copy is offered for a move" }
                return required.allSatisfy { text.contains($0) } ? nil : "role status not stated"
            }
        )
    }

    private static func pressure(_ node: FleetNode, level: NodeHealthLevel, names: [String]) -> AdvisoryPrompt {
        let name = oneLine(node.effectiveName)
        let t = node.telemetry
        var reasons: [String] = []
        if t.swapUsedGB >= 0.15 { reasons.append("using \(String(format: "%.1f", t.swapUsedGB)) GB of swap") }
        if t.ramUsageRatio >= 0.85 { reasons.append("using \(Int((t.ramUsageRatio * 100).rounded()))% of its memory") }
        if t.cpuPercent >= 88 { reasons.append("using \(Int(t.cpuPercent.rounded()))% of its CPU") }
        if t.thermal == .serious || t.thermal == .critical { reasons.append("in a \(t.thermal.label.lowercased()) thermal state") }
        let reason = reasons.joined(separator: " and ")
        let facts = "Mac: \(name)\nStatus: \(level == .degraded ? "degraded" : "needs watching")\nReason: \(reason)"
        let status = level == .degraded ? "is degraded" : "needs watching"
        return AdvisoryPrompt(
            prompt: AssistantPrompt(
                system: summarySystem,
                examples: [
                    .init(user: "Mac: Field Mac\nStatus: \(level == .degraded ? "degraded" : "needs watching")\nReason: using 0.6 GB of swap",
                          answer: "Field Mac \(status) because it is using 0.6 GB of swap."),
                    .init(user: "Mac: Desk Mac\nStatus: \(level == .degraded ? "degraded" : "needs watching")\nReason: using 91% of its memory",
                          answer: "Desk Mac \(status) because it is using 91% of its memory.")
                ],
                user: facts
            ),
            check: { text in
                if let problem = commonProblem(text, facts: facts, names: names) { return problem }
                guard text.contains(name) else { return "Mac not named" }
                guard numbers(in: reason).isSubset(of: numbers(in: text)) else { return "reason not stated" }
                if reason.contains("thermal"), !text.contains("thermal") { return "reason not stated" }
                return text.contains("healthy") || text.contains("unavailable") ? "wrong status" : nil
            }
        )
    }

    // MARK: Checks

    /// Rejects invented numbers, Macs that are not in the facts, leaked examples and speculation.
    static func commonProblem(_ text: String, facts: String, names: [String]) -> String? {
        if text.count < 12 { return "answer too short" }
        if text.count > maximumLength { return "answer too long" }
        guard let last = text.last, ".!".contains(last) else { return "unfinished sentence" }
        if !numbers(in: text).isSubset(of: numbers(in: facts)) { return "a number is not in the facts" }
        var remaining = text
        for name in names.sorted(by: { $0.count > $1.count }) where facts.contains(name) {
            remaining = remaining.replacingOccurrences(of: name, with: "")
        }
        if names.contains(where: { !$0.isEmpty && !facts.contains($0) && remaining.contains($0) }) { return "another Mac is named" }
        if exampleNames.contains(where: { !facts.contains($0) && text.contains($0) }) { return "an example leaked into the answer" }
        if ["Role:", "Mac:", "Status:", "Reason:", "Why:"].contains(where: text.contains) { return "a prompt label is in the answer" }
        let lower = text.lowercased()
        let lowerFacts = facts.lowercased()
        if speculation.contains(where: { lower.contains($0) && !lowerFacts.contains($0) }) { return "speculation" }
        if overstatements.contains(where: { lower.contains($0) && !lowerFacts.contains($0) }) { return "a held role is overstated" }
        return nil
    }

    static func numbers(in text: String) -> Set<String> {
        Set(text.matches(of: /\d+(\.\d+)?/).map { String($0.output.0) })
    }

    private static func oneLine(_ text: String) -> String {
        String(text.components(separatedBy: .newlines).joined(separator: " ").prefix(60))
    }
}
