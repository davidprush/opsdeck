import SwiftUI
import OpsDeckCore
import OpsDeckRoles
import OpsDeckHealth
import OpsDeckAssistant

// MARK: - Health & Alerts (+ optional HiveDeck tile)

struct HealthAndAlertsPanel: View {
    @Bindable var vm: OpsDeckViewModel
    let m: DeckMetrics
    let padding: CGFloat

    var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: m.isTight ? 5 : m.s(7)) {
            HStack(spacing: 4) {
                DeckSectionLabel(text: "HEALTH & ALERTS", color: p.green, size: m.f(10.5))
                Spacer(minLength: 2)
                DeckPill(text: "v1 TOOLS", color: p.green, size: m.f(9, floor: 7.5))
            }
            VStack(spacing: 0) {
                ForEach(vm.nodes.prefix(4)) { node in
                    nodeRow(node, p: p).frame(height: m.s(m.isTight ? 25 : 21))
                }
            }
            if vm.nodes.count == 1, let local = vm.nodes.first {
                localStats(local, p: p)
            }
            DeckSectionLabel(text: alertTitle, color: p.textSecondary, size: m.f(10))
            alertList(p: p)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            if vm.showHiveDeckTile && vm.hiveDeckStatus.isAvailable {
                hiveDeckTile(p: p)
            }
        }
        .deckPanel(p, padding: padding)
    }

    private var alertLimit: Int { 2 }

    private var alertTitle: String {
        let hidden = vm.alerts.count - alertLimit
        return hidden > 0 ? "ALERTS · +\(hidden) IN ALERTS TAB" : "ALERTS"
    }

    private func nodeRow(_ node: FleetNode, p: OpsDeckPalette) -> some View {
        let health = HealthEvaluator.evaluateNode(node, rolePlan: vm.rolePlan)
        return HStack(spacing: 5) {
            Circle()
                .fill(node.isOnline ? p.healthColor(health.level) : p.textMuted)
                .frame(width: 7, height: 7)
            Text(node.effectiveName)
                .font(.system(size: m.f(12.5, floor: 10), weight: .semibold))
                .foregroundStyle(node.isOnline ? p.textPrimary : p.textSecondary)
                .minimumScaleFactor(0.75)
            Spacer(minLength: 3)
            Text(health.level.rawValue)
                .font(.system(size: m.f(10, floor: 8.5), weight: .bold, design: .monospaced))
                .foregroundStyle(p.healthColor(health.level))
                .fixedSize()
            if !m.isTight {
                Text(health.statusDetail)
                    .font(.system(size: m.f(10.5), design: .monospaced))
                    .foregroundStyle(p.textSecondary)
                    .minimumScaleFactor(0.8)
                    .frame(width: m.s(72), alignment: .trailing)
            }
        }
        .lineLimit(1)
    }

    private func localStats(_ node: FleetNode, p: OpsDeckPalette) -> some View {
        let t = node.telemetry
        let drive = t.volumes.first.map { "\(Int($0.availableGB.rounded())) GB" } ?? "—"
        return HStack(spacing: m.s(6)) {
            stat("RAM FREE", "\(Int(t.ramFreeGB.rounded())) GB", p)
            stat("DISK FREE", drive, p)
            stat("THERMAL", t.thermal.label, p)
        }
    }

    private func stat(_ title: String, _ value: String, _ p: OpsDeckPalette) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: m.f(8.5, floor: 7.5), weight: .bold, design: .monospaced))
                .foregroundStyle(p.textSecondary)
            Text(value)
                .font(.system(size: m.f(12.5, floor: 10), weight: .semibold, design: .monospaced))
                .foregroundStyle(p.textPrimary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, m.s(7))
        .padding(.vertical, m.s(5))
        .frame(maxWidth: .infinity, alignment: .leading)
        .deckInset(p)
    }

    @ViewBuilder
    private func alertList(p: OpsDeckPalette) -> some View {
        if vm.alerts.isEmpty {
            Text("No active alerts. Reachability, swap, memory and thermal alerts appear here.")
                .font(.system(size: m.f(11.5, floor: 10)))
                .foregroundStyle(p.textSecondary)
                .minimumScaleFactor(0.8)
                .padding(m.s(9))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .deckInset(p)
        } else {
            VStack(spacing: m.s(5)) {
                ForEach(vm.alerts.prefix(alertLimit)) { alert in
                    let color = alert.severity == .critical ? p.red : p.amber
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Circle().fill(color).frame(width: 6, height: 6)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(alert.title)
                                .font(.system(size: m.f(12, floor: 10), weight: .medium))
                                .foregroundStyle(p.textPrimary)
                                .lineLimit(m.isTight ? 2 : 1)
                                .minimumScaleFactor(0.8)
                            if !m.isTight {
                                Text(alert.detail)
                                    .font(.system(size: m.f(10.2)))
                                    .foregroundStyle(p.textSecondary)
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.8)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, m.s(8))
                    .padding(.vertical, 3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .deckInset(p)
                }
            }
        }
    }

    private func hiveDeckTile(p: OpsDeckPalette) -> some View {
        VStack(alignment: .leading, spacing: m.s(3)) {
            HStack(spacing: 4) {
                DeckSectionLabel(text: m.isTight ? "HIVEDECK" : "HIVEDECK SWARM STATUS", color: p.blue, size: m.f(9.5))
                Spacer(minLength: 2)
                DeckPill(text: "OPTIONAL TILE", color: p.textSecondary, size: m.f(8, floor: 7), filled: false)
            }
            Text(vm.hiveDeckStatus.summary)
                .font(.system(size: m.f(11.5, floor: 9.5)))
                .foregroundStyle(p.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Button { vm.openHiveDeck() } label: {
                Text("Open in HiveDeck →")
                    .font(.system(size: m.f(11.5, floor: 10), weight: .semibold))
                    .foregroundStyle(p.blue)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, m.s(9))
        .padding(.vertical, m.s(6))
        .frame(maxWidth: .infinity, alignment: .leading)
        .deckInset(p, stroke: p.blue.opacity(0.4))
    }
}

// MARK: - MLX Assistant

struct AssistantPanel: View {
    @Bindable var vm: OpsDeckViewModel
    let m: DeckMetrics
    let padding: CGFloat

    var body: some View {
        let p = vm.palette
        let report = vm.advisory
        VStack(alignment: .leading, spacing: m.isTight ? 5 : m.s(7)) {
            HStack(spacing: 4) {
                DeckSectionLabel(text: "MLX ASSISTANT", color: p.purple, size: m.f(10.5))
                Spacer(minLength: 2)
                DeckPill(text: "v1 · ADVISORY", color: p.purple, size: m.f(9, floor: 7.5))
            }
            if let hint = report?.hints.first {
                DeckSectionLabel(text: "ROLE-PLACEMENT HINT", color: p.textSecondary, size: m.f(10))
                VStack(alignment: .leading, spacing: m.s(7)) {
                    Text("\(hint.headline). \(hint.rationale)")
                        .font(.system(size: m.f(12.5, floor: 10.5), weight: .medium))
                        .foregroundStyle(p.textPrimary)
                        .minimumScaleFactor(0.8)
                    if let action = hint.suggestedAction {
                        DeckButton(title: "Add to Plan…", foreground: p.textPrimary, fill: p.purple.opacity(0.22), stroke: p.purple.opacity(0.6),
                                   size: m.f(11.5, floor: 10), height: m.s(27), fillsWidth: false) {
                            vm.requestRoleAction(action)
                        }
                    }
                }
                .padding(m.isTight ? 6 : m.s(9))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .deckInset(p)
            }
            if let summary = report?.healthSummary {
                DeckSectionLabel(text: "HEALTH SUMMARY", color: p.textSecondary, size: m.f(10))
                Text(summary)
                    .font(.system(size: m.f(12, floor: 10)))
                    .foregroundStyle(p.textPrimary)
                    .minimumScaleFactor(0.8)
                    .padding(m.isTight ? 6 : m.s(9))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .deckInset(p)
            }
            Text(footer(report))
                .font(.system(size: m.f(10), design: .monospaced))
                .foregroundStyle(p.purple)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
        }
        .deckPanel(p, padding: padding)
    }

    /// Short form for the panel. The ASSISTANT tab names the cached model in full.
    private func footer(_ report: AssistantAdvisoryReport?) -> String {
        report?.runtimeMode == .deterministicFallback
            ? "On-device fallback · suggests only, never acts"
            : "On-device MLX · suggests only, never acts"
    }
}

// MARK: - Changes & Events

struct ChangesEventsPanel: View {
    @Bindable var vm: OpsDeckViewModel
    let m: DeckMetrics
    let padding: CGFloat
    @State private var showAll = false

    var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: m.isTight ? 5 : m.s(7)) {
            HStack(spacing: 4) {
                DeckSectionLabel(text: "CHANGES & EVENTS", color: p.textDetail, size: m.f(10.5))
                Spacer(minLength: 2)
                Button { showAll = true } label: {
                    Text("All")
                        .font(.system(size: m.f(11, floor: 10), weight: .semibold))
                        .foregroundStyle(p.blue)
                        .padding(.horizontal, 3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showAll) { fullFeed(p: p) }
            }
            feed(p: p)
        }
        .deckPanel(p, padding: padding)
    }

    /// Shows only whole entries. Older entries stay available from All.
    private func feed(p: OpsDeckPalette) -> some View {
        GeometryReader { geo in
            let minimumRow = m.isTight ? 32 : m.s(36)
            let shown = DeckMetrics.wholeRows(available: geo.size.height, count: vm.events.count, rowHeight: minimumRow)
            let rowHeight = DeckMetrics.rowHeight(available: geo.size.height, count: shown, spacing: 0, min: minimumRow, max: m.s(56))
            VStack(alignment: .leading, spacing: 0) {
                ForEach(vm.events.prefix(shown)) { event in
                    eventRow(event, p: p, lines: rowHeight >= m.s(46) ? 2 : 1)
                        .frame(height: rowHeight)
                }
                if vm.events.count <= 2 {
                    Text("Pairings, role plan changes and Macs coming online or going offline are listed here.")
                        .font(.system(size: m.f(11.5, floor: 10)))
                        .foregroundStyle(p.textSecondary)
                        .minimumScaleFactor(0.8)
                        .padding(m.s(9))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .deckInset(p)
                }
            }
        }
    }

    private func eventRow(_ event: FleetEvent, p: OpsDeckPalette, lines: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: m.s(5)) {
            Circle().fill(toneColor(event.tone, p: p)).frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.relativeTime())
                    .font(.system(size: m.f(10), design: .monospaced))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                Text(event.message)
                    .font(.system(size: m.isTight ? 9.5 : m.f(11.3)))
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(lines)
                    .minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
    }

    private func fullFeed(p: OpsDeckPalette) -> some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(vm.events) { event in eventRow(event, p: p, lines: 4) }
            }
            .padding(14)
        }
        .frame(width: 320, height: 360)
        .background(p.card)
    }

    private func toneColor(_ tone: EventTone, p: OpsDeckPalette) -> Color {
        switch tone {
        case .info: return p.blue
        case .success: return p.green
        case .warning: return p.amber
        case .error: return p.red
        }
    }
}
