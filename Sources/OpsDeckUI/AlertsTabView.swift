import SwiftUI
import OpsDeckCore
import OpsDeckHealth

public struct AlertsTabView: View {
    @Bindable public var vm: OpsDeckViewModel
    @State private var selectedSeverity: AlertSeverity? = nil

    public init(vm: OpsDeckViewModel) {
        self.vm = vm
    }

    public var body: some View {
        GeometryReader { geo in
            let p = vm.palette
            let m = DeckMetrics(contentSize: geo.size)
            let filtered = vm.alerts.filter { selectedSeverity == nil || $0.severity == selectedSeverity }
            VStack(alignment: .leading, spacing: m.s(9)) {
                header(count: filtered.count, m: m, p: p)
                GeometryReader { area in
                    content(filtered, area: area.size, m: m, p: p)
                }
            }
            .deckPanel(p, padding: m.isTight ? 10 : m.s(13))
        }
    }

    private func header(count: Int, m: DeckMetrics, p: OpsDeckPalette) -> some View {
        HStack(spacing: m.s(6)) {
            DeckSectionLabel(text: "FLEET ALERTS (\(count))", color: p.amber, size: m.f(11), isTitle: true)
                .padding(.trailing, m.s(6))
            filterPill("ALL", severity: nil, m: m, p: p)
            ForEach(AlertSeverity.allCases) { severity in
                filterPill(severity.rawValue, severity: severity, m: m, p: p)
            }
            Spacer(minLength: 4)
            if vm.alerts.contains(where: { !$0.acknowledged }) {
                DeckButton(title: "Acknowledge All", foreground: p.textPrimary, fill: p.surface, stroke: p.borderStrong,
                           size: m.f(11.5, floor: 10), height: m.s(27), fillsWidth: false) { vm.acknowledgeAllAlerts() }
            }
        }
    }

    /// Alerts take the height they need. The checks panel fills the rest.
    private func content(_ alerts: [FleetAlert], area: CGSize, m: DeckMetrics, p: OpsDeckPalette) -> some View {
        let gap = m.s(7)
        let rows = CGFloat(max(1, alerts.count))
        let listHeight = min(rows * m.s(104) + (rows - 1) * gap, area.height - m.s(200))
        let rowHeight = DeckMetrics.rowHeight(available: listHeight, count: alerts.count, spacing: gap, min: m.s(58), max: m.s(104))
        return VStack(alignment: .leading, spacing: m.s(10)) {
            Group {
                if alerts.isEmpty {
                    VStack(spacing: m.s(5)) {
                        Text(vm.alerts.isEmpty ? "No alerts" : "No alerts at this level")
                            .font(.system(size: m.f(14, floor: 12), weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                        Text(vm.alerts.isEmpty ? "Every check below is clear on every Mac." : "Choose ALL to see every alert.")
                            .font(.system(size: m.f(12, floor: 10)))
                            .foregroundStyle(p.textSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .deckInset(p)
                } else {
                    ScrollView(.vertical) {
                        VStack(spacing: gap) {
                            ForEach(alerts) { alert in row(alert, m: m, p: p).frame(height: rowHeight) }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            .frame(height: listHeight)
            HealthChecksPanel(vm: vm, m: m)
        }
    }

    private func row(_ alert: FleetAlert, m: DeckMetrics, p: OpsDeckPalette) -> some View {
        HStack(spacing: m.s(12)) {
            DeckPill(text: alert.severity.rawValue, color: color(alert.severity, p), size: m.f(10, floor: 8.5))
                .frame(width: m.s(78), alignment: .leading)
            VStack(alignment: .leading, spacing: m.s(4)) {
                Text(alert.title)
                    .font(.system(size: m.f(14.5, floor: 12), weight: .semibold))
                    .foregroundStyle(alert.acknowledged ? p.textSecondary : p.textPrimary)
                    .lineLimit(1)
                Text(alert.detail)
                    .font(.system(size: m.f(12.5, floor: 10.5)))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(2)
            }
            .minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            if alert.acknowledged {
                DeckSectionLabel(text: "ACKNOWLEDGED", color: p.textSecondary, size: m.f(10)).fixedSize()
            } else {
                DeckButton(title: "Acknowledge", foreground: p.textPrimary, fill: p.card, stroke: p.borderStrong,
                           size: m.f(11.5, floor: 10), height: m.s(28), fillsWidth: false) { vm.acknowledgeAlert(alert) }
                    .fixedSize()
            }
        }
        .padding(.horizontal, m.s(12))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .deckInset(p)
    }

    private func color(_ severity: AlertSeverity, _ p: OpsDeckPalette) -> Color {
        switch severity {
        case .critical: return p.red
        case .warning, .watch: return p.amber
        case .info: return p.blue
        }
    }

    private func filterPill(_ label: String, severity: AlertSeverity?, m: DeckMetrics, p: OpsDeckPalette) -> some View {
        let count = severity.map { level in vm.alerts.filter { $0.severity == level }.count } ?? vm.alerts.count
        let selected = selectedSeverity == severity
        return Button { selectedSeverity = severity } label: {
            Text(p.chrome("\(label) \(count)"))
                .font(.system(size: m.f(10), weight: .bold, design: p.mono))
                .foregroundStyle(selected ? p.blue : p.textSecondary)
                .fixedSize()
                .padding(.horizontal, m.s(8))
                .padding(.vertical, m.s(4))
                .background(selected ? p.blue.opacity(0.16) : p.surface)
                .overlay(Capsule().stroke(selected ? p.blue.opacity(0.6) : p.border, lineWidth: 1))
                .clipShape(Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
