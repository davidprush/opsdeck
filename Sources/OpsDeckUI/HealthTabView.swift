import SwiftUI
import OpsDeckCore
import OpsDeckRoles
import OpsDeckHealth

public struct HealthTabView: View {
    @Bindable public var vm: OpsDeckViewModel

    public init(vm: OpsDeckViewModel) {
        self.vm = vm
    }

    public var body: some View {
        GeometryReader { geo in
            let p = vm.palette
            let m = DeckMetrics(contentSize: geo.size)
            VStack(alignment: .leading, spacing: m.s(9)) {
                HStack {
                    DeckSectionLabel(text: "LIVE FLEET HEALTH · USERLAND SAMPLER", color: p.green, size: m.f(11), isTitle: true)
                    Spacer(minLength: 4)
                    Text(m.isTight ? "No admin access needed" : "No admin access needed · independent of Ops Centre")
                        .font(.system(size: m.f(10.5, floor: 9.5), design: p.mono))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                }
                GeometryReader { area in
                    content(area: area.size, m: m, p: p)
                }
            }
            .deckPanel(p, padding: m.isTight ? 10 : m.s(13))
        }
    }

    /// Cards share the height. When a small fleet leaves room, the checks panel uses it.
    private func content(area: CGSize, m: DeckMetrics, p: OpsDeckPalette) -> some View {
        let gap = m.s(8)
        let count = vm.nodes.count
        let capped = CGFloat(count) * m.s(215) + CGFloat(count) * gap
        let showChecks = area.height - capped >= m.s(150)
        let cardHeight = DeckMetrics.rowHeight(
            available: area.height, count: count, spacing: gap, min: m.s(132), max: showChecks ? m.s(215) : .infinity
        )
        return VStack(spacing: gap) {
            ScrollView(.vertical) {
                VStack(spacing: gap) {
                    ForEach(vm.nodes) { node in
                        HealthNodeCard(vm: vm, node: node, m: m).frame(height: cardHeight)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: showChecks ? capped - gap : area.height)
            if showChecks {
                HealthChecksPanel(vm: vm, m: m)
            }
        }
    }
}

struct HealthNodeCard: View {
    @Bindable var vm: OpsDeckViewModel
    let node: FleetNode
    let m: DeckMetrics

    var body: some View {
        let p = vm.palette
        let level = HealthEvaluator.evaluateNode(node, rolePlan: vm.rolePlan).level
        VStack(alignment: .leading, spacing: m.s(7)) {
            HStack(spacing: m.s(8)) {
                Text(node.effectiveName)
                    .font(.system(size: m.f(16), weight: .bold))
                    .foregroundStyle(node.isOnline ? p.textPrimary : p.textSecondary)
                    .lineLimit(1)
                Text(node.coreSummary.isEmpty ? node.chipName : node.coreSummary)
                    .font(.system(size: m.f(11.5, floor: 10), design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                if node.isLocal {
                    DeckPill(text: "THIS MAC", color: p.blue, size: m.f(8.5, floor: 7.5))
                }
                Spacer(minLength: 4)
                DeckPill(text: level.rawValue, color: p.healthColor(level), size: m.f(10, floor: 8.5))
            }
            HStack(spacing: m.s(6)) {
                if node.isOnline { onlineTiles(p) } else { offlineTiles(p) }
            }
            .frame(maxHeight: .infinity)
            footer(p)
        }
        .padding(m.s(11))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .deckInset(p)
    }

    @ViewBuilder
    private func onlineTiles(_ p: OpsDeckPalette) -> some View {
        let t = node.telemetry
        tile("CPU", "\(Int(t.cpuPercent.rounded()))%", ratio: t.cpuPercent / 100, color: p.blue, p: p)
        tile("RAM", "\(Int(t.ramUsedGB.rounded())) / \(Int(t.ramTotalGB.rounded())) GB", ratio: t.ramUsageRatio, color: p.blue, p: p)
        tile("SWAP", t.swapUsedGB < 0.05 ? "0 MB" : String(format: "%.1f GB", t.swapUsedGB), ratio: t.swapUsageRatio,
             color: t.swapUsedGB >= 0.15 ? p.amber : p.blue, p: p)
        tile("GPU", "\(Int(t.gpuPercent.rounded()))%", ratio: t.gpuPercent / 100, color: p.purple, p: p)
        if let volume = t.volumes.first {
            tile("STORAGE", "\(Int(volume.availableGB.rounded()).formatted()) GB free", ratio: volume.usedPercent / 100,
                 color: volume.usedPercent >= 90 ? p.amber : p.blue, p: p)
        }
        tile("THERMAL", t.thermal.label, ratio: nil, color: p.blue, p: p)
    }

    @ViewBuilder
    private func offlineTiles(_ p: OpsDeckPalette) -> some View {
        let held = vm.rolePlan.heldOnlyOffline(on: node.id, in: vm.nodes).count
        tile("LAST SEEN", node.lastSeenLabel(), ratio: nil, color: p.blue, p: p)
        tile("LAST LINK", node.linkType.badgeLabel, ratio: nil, color: p.blue, p: p)
        tile("MEMORY", "\(Int(node.memoryTotalGB.rounded())) GB", ratio: nil, color: p.blue, p: p)
        tile("ROLES HELD", "\(held)", ratio: nil, color: p.blue, p: p)
    }

    private func tile(_ title: String, _ value: String, ratio: Double?, color: Color, p: OpsDeckPalette) -> some View {
        VStack(alignment: .leading, spacing: m.s(4)) {
            DeckSectionLabel(text: title, color: p.textSecondary, size: m.f(10.5))
            Text(value)
                .font(.system(size: m.f(18, floor: 12), weight: .semibold, design: p.mono))
                .foregroundStyle(node.isOnline ? p.textPrimary : p.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            if let ratio {
                Capsule().fill(p.track)
                    .overlay(alignment: .leading) {
                        GeometryReader { geo in
                            Capsule().fill(color).frame(width: ratio > 0 ? max(3, geo.size.width * min(1, ratio)) : 0)
                        }
                    }
                    .frame(height: m.s(6))
            } else if node.isOnline {
                Color.clear.frame(height: m.s(6)) // keeps the values in one line across the row
            }
        }
        .padding(.horizontal, m.s(9))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(p.card)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func footer(_ p: OpsDeckPalette) -> some View {
        let alerts = vm.alerts.filter { $0.nodeID == node.id }
        let held = vm.rolePlan.heldOnlyOffline(on: node.id, in: vm.nodes)
        return HStack(spacing: m.s(10)) {
            if node.isOnline {
                Text("\(node.linkDetail.isEmpty ? node.linkType.badgeLabel : node.linkDetail) · \(node.telemetry.uptimeFormatted)")
                    .foregroundStyle(p.textDetail)
                Spacer(minLength: 4)
                Text(alerts.isEmpty ? "No alerts" : alerts.map(\.title).joined(separator: ", "))
                    .foregroundStyle(alerts.isEmpty ? p.textSecondary : p.amber)
            } else {
                Text((held.isEmpty ? "No roles held. " : "")
                    + (vm.rolePlan.offlineRolesNote(on: node.id, in: vm.nodes) ?? "OpsDeck keeps working while this Mac is away."))
                    .foregroundStyle(held.isEmpty ? p.textSecondary : p.amber)
                Spacer(minLength: 0)
            }
        }
        .font(.system(size: m.f(11.5, floor: 10), weight: .medium))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

/// What OpsDeck checks on each Mac, and whether each check is clear now.
struct HealthChecksPanel: View {
    @Bindable var vm: OpsDeckViewModel
    let m: DeckMetrics

    var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: m.s(6)) {
            DeckSectionLabel(text: "WHAT OPSDECK CHECKS", color: p.textSecondary, size: m.f(10))
            GeometryReader { geo in
                let gap = m.s(5)
                let height = DeckMetrics.rowHeight(
                    available: geo.size.height, count: HealthCheck.all.count, spacing: gap, min: m.s(20), max: .infinity
                )
                VStack(spacing: gap) {
                    ForEach(HealthCheck.all) { check in
                        row(check, stacked: height >= m.s(44), p: p).frame(height: height)
                    }
                }
            }
        }
    }

    private func row(_ check: HealthCheck, stacked: Bool, p: OpsDeckPalette) -> some View {
        let active = check.alerts(in: vm.alerts)
        let color = active.isEmpty ? p.green : (active.contains { $0.severity == .critical } ? p.red : p.amber)
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: m.s(3))) : AnyLayout(HStackLayout(spacing: m.s(10)))
        return HStack(spacing: m.s(10)) {
            Circle().fill(color).frame(width: m.s(8), height: m.s(8))
            layout {
                Text(check.name)
                    .font(.system(size: m.f(13, floor: 11), weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                    .frame(width: stacked ? nil : m.s(96), alignment: .leading)
                Text(check.rule)
                    .font(.system(size: m.f(12, floor: 10)))
                    .foregroundStyle(p.textSecondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            Text(active.isEmpty ? "Clear" : "\(active.count) active")
                .font(.system(size: m.f(12, floor: 10), weight: .semibold))
                .foregroundStyle(color)
        }
        .padding(.horizontal, m.s(12))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .deckInset(p)
    }
}
