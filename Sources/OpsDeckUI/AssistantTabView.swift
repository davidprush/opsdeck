import SwiftUI
import OpsDeckCore
import OpsDeckRoles
import OpsDeckHealth
import OpsDeckAssistant

public struct AssistantTabView: View {
    @Bindable public var vm: OpsDeckViewModel

    public init(vm: OpsDeckViewModel) {
        self.vm = vm
    }

    public var body: some View {
        GeometryReader { geo in
            let p = vm.palette
            let m = DeckMetrics(contentSize: geo.size)
            let gap: CGFloat = m.isTight ? 8 : 10
            VStack(spacing: gap) {
                header(m: m, p: p)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: gap) {
                    advice(m: m, p: p)
                    VStack(spacing: gap) {
                        facts(m: m, p: p)
                        origin(m: m, p: p).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(width: (geo.size.width * 0.41).rounded())
                }
            }
        }
    }

    private func header(m: DeckMetrics, p: OpsDeckPalette) -> some View {
        HStack(spacing: m.s(10)) {
            VStack(alignment: .leading, spacing: m.s(3)) {
                DeckSectionLabel(text: "MLX ASSISTANT · v1 ADVISORY ONLY", color: p.purple, size: m.f(11), isTitle: true)
                Text(vm.assistant.footer)
                    .font(.system(size: m.f(12.5, floor: 10.5)))
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            Spacer(minLength: 4)
            if vm.assistant.status == .generating {
                ProgressView().controlSize(.small)
            }
            DeckButton(title: "Refresh Advice", foreground: p.textPrimary, fill: p.purple.opacity(0.2), stroke: p.purple.opacity(0.6),
                       size: m.f(12, floor: 10), height: m.s(30), fillsWidth: false) { vm.refreshAdvisory() }
                .disabled(vm.assistant.status == .generating)
        }
        .deckPanel(p, padding: m.isTight ? 10 : m.s(13))
    }

    // MARK: Advice

    private func advice(m: DeckMetrics, p: OpsDeckPalette) -> some View {
        let report = vm.advisory
        let hints = report?.hints ?? []
        return VStack(alignment: .leading, spacing: m.s(8)) {
            sectionTitle("FLEET HEALTH SUMMARY", source: report?.summarySource, m: m, p: p)
            Text(report?.healthSummary ?? "")
                .font(.system(size: m.f(17, floor: 13)))
                .lineSpacing(m.s(3))
                .foregroundStyle(p.textPrimary)
                .minimumScaleFactor(0.75)
                .textSelection(.enabled)
                .padding(m.s(12))
                .frame(maxWidth: .infinity, maxHeight: m.s(170), alignment: .leading)
                .deckInset(p)
            sectionTitle("ROLE-PLACEMENT HINTS (\(hints.count))", source: nil, m: m, p: p)
            GeometryReader { geo in
                let gap = m.s(7)
                let showChecks = hints.count == 1 && geo.size.height >= m.s(260)
                let listHeight = showChecks ? m.s(100) : geo.size.height
                let rowHeight = DeckMetrics.rowHeight(available: listHeight, count: hints.count, spacing: gap, min: m.s(92), max: .infinity)
                VStack(alignment: .leading, spacing: m.s(8)) {
                    ScrollView(.vertical) {
                        VStack(spacing: gap) {
                            ForEach(hints) { hint in hintRow(hint, m: m, p: p).frame(height: rowHeight) }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: listHeight)
                    if showChecks { plannerChecks(m: m, p: p) }
                }
            }
            .layoutPriority(1)
            .frame(maxHeight: .infinity)
        }
        .deckPanel(p, padding: m.isTight ? 10 : m.s(13))
    }

    /// The situations that lead to a hint. Shown when a single hint leaves room.
    private func plannerChecks(m: DeckMetrics, p: OpsDeckPalette) -> some View {
        let unassigned = vm.rolePlan.roles.filter { vm.rolePlan.nodeIDs(for: $0.id).isEmpty }.count
        let pressured = vm.nodes.filter { $0.isOnline && ($0.telemetry.ramUsageRatio >= 0.85 || $0.telemetry.swapUsedGB >= 0.5) }.count
        return VStack(alignment: .leading, spacing: m.s(7)) {
            DeckSectionLabel(text: "WHAT LEADS TO A HINT", color: p.textSecondary, size: m.f(10.5))
            checkRow("Roles only on an unavailable Mac", vm.rolePlan.heldOnlyOffline(in: vm.nodes).count, m: m, p: p)
            checkRow("Roles with no Mac yet", unassigned, m: m, p: p)
            checkRow("Macs low on memory", pressured, m: m, p: p)
        }
    }

    private func checkRow(_ title: String, _ count: Int, m: DeckMetrics, p: OpsDeckPalette) -> some View {
        HStack(spacing: m.s(9)) {
            Circle().fill(count == 0 ? p.green : p.amber).frame(width: m.s(8), height: m.s(8))
            Text(title)
                .font(.system(size: m.f(13.5, floor: 11)))
                .foregroundStyle(p.textPrimary)
            Spacer(minLength: 4)
            Text(count == 0 ? "None" : "\(count)")
                .font(.system(size: m.f(13, floor: 11), weight: .semibold))
                .foregroundStyle(count == 0 ? p.green : p.amber)
        }
        .padding(.horizontal, m.s(12))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .deckInset(p)
    }

    private func sectionTitle(_ text: String, source: AssistantTextSource?, m: DeckMetrics, p: OpsDeckPalette) -> some View {
        HStack {
            DeckSectionLabel(text: text, color: p.textSecondary, size: m.f(10.5))
            Spacer(minLength: 4)
            if let source { sourcePill(source, m: m, p: p) }
        }
    }

    private func sourcePill(_ source: AssistantTextSource, m: DeckMetrics, p: OpsDeckPalette) -> some View {
        DeckPill(text: source == .mlx ? "MLX TEXT" : "BUILT-IN RULE", color: source == .mlx ? p.purple : p.textSecondary, size: m.f(9, floor: 7.5))
    }

    private func hintRow(_ hint: RolePlacementHint, m: DeckMetrics, p: OpsDeckPalette) -> some View {
        VStack(alignment: .leading, spacing: m.s(6)) {
            HStack(spacing: m.s(6)) {
                Text(hint.headline)
                    .font(.system(size: m.f(16, floor: 13), weight: .bold))
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                sourcePill(hint.source, m: m, p: p)
            }
            HStack(spacing: m.s(12)) {
                Text(hint.rationale)
                    .font(.system(size: m.f(15, floor: 12)))
                    .foregroundStyle(p.textDetail)
                    .lineLimit(4)
                    .minimumScaleFactor(0.8)
                    .textSelection(.enabled)
                Spacer(minLength: 4)
                if let action = hint.suggestedAction {
                    DeckButton(title: "Add to Plan…", foreground: p.textPrimary, fill: p.purple.opacity(0.22), stroke: p.purple.opacity(0.6),
                               size: m.f(12, floor: 10), height: m.s(30), fillsWidth: false) { vm.requestRoleAction(action) }
                        .fixedSize()
                }
            }
        }
        .padding(.horizontal, m.s(12))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .deckInset(p)
    }

    // MARK: Facts

    private func facts(m: DeckMetrics, p: OpsDeckPalette) -> some View {
        VStack(alignment: .leading, spacing: m.s(8)) {
            DeckSectionLabel(text: "FACTS BEHIND THIS ADVICE", color: p.blue, size: m.f(10.5), isTitle: true)
            if vm.nodes.count == 1, let node = vm.nodes.first {
                soloFacts(node, m: m, p: p)
            } else {
                GeometryReader { geo in
                    let gap = m.s(6)
                    let rowHeight = DeckMetrics.rowHeight(available: geo.size.height, count: vm.nodes.count, spacing: gap, min: m.s(66), max: .infinity)
                    ScrollView(.vertical) {
                        VStack(spacing: gap) {
                            ForEach(vm.nodes) { node in factRow(node, m: m, p: p).frame(height: rowHeight) }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
        }
        .deckPanel(p, padding: m.isTight ? 10 : m.s(13))
    }

    private func soloFacts(_ node: FleetNode, m: DeckMetrics, p: OpsDeckPalette) -> some View {
        let t = node.telemetry
        let level = HealthEvaluator.evaluateNode(node, rolePlan: vm.rolePlan).level
        let roles = vm.rolePlan.roles(on: node.id).map(\.name)
        let rows: [(String, String, Color)] = [
            ("Mac", node.effectiveName, p.textPrimary),
            ("Status", level.rawValue.capitalized, p.healthColor(level)),
            ("Memory", "\(Int(t.ramFreeGB.rounded())) GB of \(Int(t.ramTotalGB.rounded())) GB free", p.textPrimary),
            ("Swap", String(format: "%.1f GB used", t.swapUsedGB), p.textPrimary),
            ("CPU", "\(Int(t.cpuPercent.rounded()))% used", p.textPrimary),
            ("Roles", roles.isEmpty ? "None assigned" : roles.joined(separator: ", "), p.textPrimary)
        ]
        return VStack(spacing: m.s(5)) {
            ForEach(rows, id: \.0) { label, value, color in
                HStack(spacing: m.s(8)) {
                    Text(label)
                        .foregroundStyle(p.textSecondary)
                        .frame(width: m.s(74), alignment: .leading)
                    Text(value)
                        .fontWeight(.medium)
                        .foregroundStyle(color)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 0)
                }
                .font(.system(size: m.f(13.5, floor: 11)))
                .lineLimit(1)
                .padding(.horizontal, m.s(10))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .deckInset(p)
            }
        }
    }

    private func factRow(_ node: FleetNode, m: DeckMetrics, p: OpsDeckPalette) -> some View {
        let level = HealthEvaluator.evaluateNode(node, rolePlan: vm.rolePlan).level
        let roles = vm.rolePlan.roles(on: node.id).map(\.name)
        let t = node.telemetry
        return VStack(alignment: .leading, spacing: m.s(4)) {
            HStack(spacing: 6) {
                Text(node.effectiveName)
                    .font(.system(size: m.f(15, floor: 12), weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                DeckPill(text: level.rawValue, color: p.healthColor(level), size: m.f(9, floor: 7.5))
            }
            Text(node.isOnline
                 ? "\(Int(t.ramFreeGB.rounded())) GB of \(Int(t.ramTotalGB.rounded())) GB free · swap \(String(format: "%.1f", t.swapUsedGB)) GB"
                 : "Last seen \(node.lastSeenLabel())")
                .font(.system(size: m.f(13, floor: 10.5)))
                .foregroundStyle(p.textDetail)
                .lineLimit(1)
            Text(roles.isEmpty ? "No roles" : "\(node.isOnline ? "Roles" : "Holds"): \(roles.joined(separator: ", "))")
                .font(.system(size: m.f(12, floor: 10)))
                .foregroundStyle(p.textSecondary)
                .lineLimit(2)
        }
        .minimumScaleFactor(0.8)
        .padding(.horizontal, m.s(10))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .deckInset(p)
    }

    // MARK: Origin

    private func origin(m: DeckMetrics, p: OpsDeckPalette) -> some View {
        let report = vm.advisory
        let generation = report?.generation
        let writer = generation == nil ? "Built-in rules" : (report?.isMixed == true ? "MLX model and built-in rules" : "MLX model on this Mac")
        return VStack(alignment: .leading, spacing: m.s(6)) {
            DeckSectionLabel(text: "HOW THIS WAS MADE", color: p.blue, size: m.f(10.5))
            line("Text", writer, m: m, p: p)
            if let generation {
                line("Model", generation.modelName, m: m, p: p)
                line("Output", "\(generation.tokenCount) tokens in \(String(format: "%.1f", generation.seconds)) s", m: m, p: p)
            } else if case .failed(let reason) = vm.assistant.status {
                line("MLX", reason, m: m, p: p)
            }
            line("Placement", "Chosen by OpsDeck's planner", m: m, p: p)
            if let report { line("Written", report.generatedAt.formatted(date: .omitted, time: .shortened), m: m, p: p) }
        }
        .deckPanel(p, padding: m.isTight ? 10 : m.s(13))
    }

    private func line(_ label: String, _ value: String, m: DeckMetrics, p: OpsDeckPalette) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: m.s(8)) {
            Text(label)
                .foregroundStyle(p.textSecondary)
                .frame(width: m.s(74), alignment: .leading)
            Text(value)
                .foregroundStyle(p.textPrimary)
                .minimumScaleFactor(0.75)
            Spacer(minLength: 0)
        }
        .font(.system(size: m.f(12, floor: 10)))
        .lineLimit(1)
    }
}
