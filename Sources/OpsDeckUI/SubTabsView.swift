import SwiftUI
import OpsDeckCore
import OpsDeckRoles
import OpsDeckHealth

// MARK: - HEALTH TAB

public struct HealthTabView: View {
    @Bindable public var vm: OpsDeckViewModel

    public init(vm: OpsDeckViewModel) {
        self.vm = vm
    }

    public var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("LIVE FLEET HEALTH · USERLAND SAMPLER")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(p.green)
                Spacer()
                Text("Zero sudo · zero powermetrics · independent of Ops Centre collector")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(p.textMuted)
            }

            ScrollView(.vertical) {
                VStack(spacing: 10) {
                    ForEach(vm.nodes) { node in
                        let summary = HealthEvaluator.evaluateNode(node, rolePlan: vm.rolePlan)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(node.effectiveName)
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(node.isOnline ? p.textPrimary : p.textMuted)
                                Text(node.coreSummary)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(p.textMuted)
                                Spacer()
                                Text(summary.level.rawValue)
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(node.isOnline ? p.green : p.amber)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background((node.isOnline ? p.green : p.amber).opacity(0.14))
                                    .clipShape(Capsule())
                            }

                            HStack(spacing: 16) {
                                statCell("CPU", node.isOnline ? "\(Int(node.telemetry.cpuPercent.rounded()))%" : "—", p: p)
                                statCell("RAM", node.isOnline ? "\(Int(node.telemetry.ramUsedGB.rounded())) / \(Int(node.telemetry.ramTotalGB.rounded())) GB" : "—", p: p)
                                statCell("SWAP", node.isOnline ? String(format: "%.2f GB", node.telemetry.swapUsedGB) : "—", p: p)
                                statCell("GPU", node.isOnline ? "\(Int(node.telemetry.gpuPercent.rounded()))%" : "—", p: p)
                                statCell("THERMAL", node.isOnline ? node.telemetry.thermal.label : "—", p: p)
                                statCell("UPTIME", node.isOnline ? node.telemetry.uptimeFormatted : "last seen \(node.lastSeenLabel())", p: p)
                                statCell("LINK", node.linkType.badgeLabel, p: p)
                            }

                            if !node.telemetry.volumes.isEmpty && node.isOnline {
                                HStack(spacing: 12) {
                                    ForEach(node.telemetry.volumes) { vol in
                                        Text("Drive \(vol.name): \(Int(vol.availableGB.rounded())) GB free / \(Int(vol.totalGB.rounded())) GB (\(Int(vol.usedPercent.rounded()))% used)")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(p.textSecondary)
                                    }
                                }
                            }
                        }
                        .padding(12)
                        .background(p.surface)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(p.card)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func statCell(_ title: String, _ value: String, p: OpsDeckPalette) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                .foregroundStyle(p.textMuted)
            Text(value)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(p.textPrimary)
        }
    }
}

// MARK: - ALERTS TAB

public struct AlertsTabView: View {
    @Bindable public var vm: OpsDeckViewModel
    @State private var selectedSeverity: AlertSeverity? = nil

    public init(vm: OpsDeckViewModel) {
        self.vm = vm
    }

    public var body: some View {
        let p = vm.palette
        let filtered = vm.alerts.filter { selectedSeverity == nil || $0.severity == selectedSeverity }

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("FLEET ALERTS (\(filtered.count))")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(p.amber)

                HStack(spacing: 6) {
                    filterPill("ALL", selected: selectedSeverity == nil, p: p) { selectedSeverity = nil }
                    ForEach(AlertSeverity.allCases) { sev in
                        filterPill(sev.rawValue, selected: selectedSeverity == sev, p: p) { selectedSeverity = sev }
                    }
                }
                .padding(.leading, 12)

                Spacer()

                if !vm.alerts.isEmpty {
                    Button {
                        vm.acknowledgeAllAlerts()
                    } label: {
                        Text("Acknowledge All")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(p.surface)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
            }

            if filtered.isEmpty {
                Text("No alerts matching filter.")
                    .font(.system(size: 12))
                    .foregroundStyle(p.textMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                ScrollView(.vertical) {
                    VStack(spacing: 8) {
                        ForEach(filtered) { alert in
                            HStack(spacing: 12) {
                                Text(alert.severity.rawValue)
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .foregroundStyle(alert.severity == .critical ? p.red : p.amber)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background((alert.severity == .critical ? p.red : p.amber).opacity(0.14))
                                    .clipShape(Capsule())

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(alert.title)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(alert.acknowledged ? p.textMuted : p.textPrimary)
                                    Text(alert.detail)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(p.textSecondary)
                                }

                                Spacer()

                                if alert.acknowledged {
                                    Text("ACKNOWLEDGED")
                                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                                        .foregroundStyle(p.textMuted)
                                } else {
                                    Button {
                                        vm.acknowledgeAlert(alert)
                                    } label: {
                                        Text("Acknowledge")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(p.textPrimary)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(p.card)
                                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(p.border, lineWidth: 1))
                                            .clipShape(RoundedRectangle(cornerRadius: 5))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(10)
                            .background(p.surface)
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(p.card)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func filterPill(_ label: String, selected: Bool, p: OpsDeckPalette, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(selected ? p.blue : p.textMuted)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(selected ? p.blue.opacity(0.16) : p.surface)
                .overlay(Capsule().stroke(selected ? p.blue.opacity(0.6) : p.border, lineWidth: 1))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - ASSISTANT TAB

public struct AssistantTabView: View {
    @Bindable public var vm: OpsDeckViewModel

    public init(vm: OpsDeckViewModel) {
        self.vm = vm
    }

    public var body: some View {
        let p = vm.palette
        let report = vm.advisory
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("MLX ASSISTANT · v1 ADVISORY ONLY")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(p.purple)
                    Text(report?.footerNote ?? "On-device MLX · suggests only, never acts")
                        .font(.system(size: 11))
                        .foregroundStyle(p.textSecondary)
                }
                Spacer()
                if let metal = report?.metalDeviceName {
                    Text("METAL: \(metal)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(p.cyan)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(p.surface)
                        .clipShape(Capsule())
                }
                Button {
                    vm.recomputeDerivedState()
                } label: {
                    Text("Refresh Advisory")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(p.purple.opacity(0.2))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.purple.opacity(0.6), lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }

            if let summary = report?.healthSummary {
                VStack(alignment: .leading, spacing: 4) {
                    Text("FLEET HEALTH SUMMARY")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(p.textMuted)
                    Text(summary)
                        .font(.system(size: 12.5))
                        .foregroundStyle(p.textPrimary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(p.surface)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            Text("ROLE-PLACEMENT HINTS (CONFIRMATION REQUIRED TO ADD TO PLAN)")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(p.textMuted)

            ScrollView(.vertical) {
                VStack(spacing: 8) {
                    ForEach(report?.hints ?? []) { hint in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(hint.headline)
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundStyle(p.textPrimary)
                                Text(hint.rationale)
                                    .font(.system(size: 11))
                                    .foregroundStyle(p.textSecondary)
                            }
                            Spacer()
                            if let action = hint.suggestedAction {
                                Button {
                                    vm.requestRoleAction(action)
                                } label: {
                                    Text("Add to Plan…")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundStyle(p.textPrimary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(p.purple.opacity(0.24))
                                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.purple.opacity(0.65), lineWidth: 1))
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(12)
                        .background(p.surface)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(p.card)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
