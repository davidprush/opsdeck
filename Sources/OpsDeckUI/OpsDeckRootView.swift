import SwiftUI
import OpsDeckCore
import OpsDeckRoles
import OpsDeckHealth

public struct OpsDeckRootView: View {
    @Bindable public var vm: OpsDeckViewModel

    public init(vm: OpsDeckViewModel) {
        self.vm = vm
    }

    public var body: some View {
        let p = vm.palette
        GeometryReader { geo in
            let compact = geo.size.width < 1020
            VStack(spacing: compact ? 8 : 10) {
                headerBar(p: p, compact: compact)
                statusStrip(p: p, compact: compact)

                Group {
                    switch vm.activeTab {
                    case .fleet:
                        FleetTabView(vm: vm, compact: compact)
                    case .roles:
                        RolesTabView(vm: vm)
                    case .health:
                        HealthTabView(vm: vm)
                    case .alerts:
                        AlertsTabView(vm: vm)
                    case .assistant:
                        AssistantTabView(vm: vm)
                    case .settings:
                        SettingsTabView(vm: vm)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, compact ? 12 : 16)
            .padding(.vertical, compact ? 10 : 12)
            .frame(width: geo.size.width, height: geo.size.height)
            .background(p.bg)
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $vm.showAddMacSheet) {
            AddMacSheet(vm: vm)
        }
        .sheet(item: Binding(
            get: { vm.pendingRoleAction.map(IdentifiableRoleAction.init) },
            set: { if $0 == nil { vm.cancelPendingRoleAction() } }
        )) { wrapped in
            RoleConfirmSheet(vm: vm, action: wrapped.action)
        }
        .sheet(item: $vm.planningMoveNode) { node in
            PlanRoleMoveSheet(vm: vm, sourceNode: node)
        }
        .sheet(item: $vm.renamingNode) { node in
            RenameLabelSheet(vm: vm, node: node)
        }
        .sheet(item: $vm.pendingRemoveNode) { node in
            RemoveMacConfirmSheet(vm: vm, node: node)
        }
        .sheet(isPresented: $vm.pendingResetConfirmation) {
            ResetFleetConfirmSheet(vm: vm)
        }
    }

    @ViewBuilder
    private func headerBar(p: OpsDeckPalette, compact: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("FLEET OPERATIONS")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(p.blue)
                    Text("·")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(p.textMuted)
                    Text("NATIVE")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(p.cyan)
                }
                Text("OpsDeck")
                    .font(.system(size: compact ? 19 : 22, weight: .bold))
                    .foregroundStyle(p.textPrimary)
                if !compact {
                    Text("Fleet roles · monitor & plan · health & alerts — native SwiftUI · standalone")
                        .font(.system(size: 10.5))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: compact ? 10 : 18) {
                ForEach(OpsDeckTab.allCases) { tab in
                    Button {
                        vm.activeTab = tab
                    } label: {
                        VStack(spacing: 4) {
                            Text(tab.rawValue)
                                .font(.system(size: compact ? 10.5 : 11.5, weight: vm.activeTab == tab ? .bold : .semibold, design: .monospaced))
                                .foregroundStyle(vm.activeTab == tab ? p.blue : p.textSecondary)
                            Rectangle()
                                .fill(vm.activeTab == tab ? p.blue : Color.clear)
                                .frame(height: 2)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 12) {
                if !compact {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("FLEET · \(vm.nodes.count) LINKED")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(p.textSecondary)
                        Text("\(vm.onlineCount) of \(vm.nodes.count) online · last check just now")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(p.textPrimary)
                    }
                }

                // HUDdy / SLATE switch
                HStack(spacing: 0) {
                    ForEach(OpsDeckThemeMode.allCases) { mode in
                        Button {
                            vm.setTheme(mode)
                        } label: {
                            Text(mode.rawValue)
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(vm.themeMode == mode ? p.textPrimary : p.textMuted)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(vm.themeMode == mode ? p.blue.opacity(0.28) : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(p.card)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    @ViewBuilder
    private func statusStrip(p: OpsDeckPalette, compact: Bool) -> some View {
        let banner = vm.fleetBanner
        let bannerColor = banner.level == .healthy ? p.green : (banner.level == .critical ? p.red : p.amber)
        HStack(spacing: compact ? 6 : 8) {
            // Fleet Health Pill
            HStack(spacing: 5) {
                Circle()
                    .fill(bannerColor)
                    .frame(width: 6, height: 6)
                Text(banner.label)
                    .lineLimit(1)
                    .fixedSize()
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(bannerColor)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(bannerColor.opacity(0.12))
            .overlay(Capsule().stroke(bannerColor.opacity(0.55), lineWidth: 1))
            .clipShape(Capsule())

            // Roles count pill
            HStack(spacing: 5) {
                Text("ROLES")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(p.textMuted)
                Text("\(vm.rolePlan.roles.count) defined")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                if !vm.heldRoles.isEmpty {
                    Text("· \(vm.heldRoles.count) held by unavailable Mac")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(p.amber)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(p.card)
            .overlay(Capsule().stroke(p.border, lineWidth: 1))
            .clipShape(Capsule())

            if !compact {
                // Link type badges
                HStack(spacing: 4) {
                    Text("LINKS")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(p.textMuted)
                        .padding(.trailing, 2)
                    linkBadge("THUNDERBOLT", color: p.blue, active: vm.activeLinkTypes.contains(.thunderbolt))
                    linkBadge("ETHERNET", color: p.amber, active: vm.activeLinkTypes.contains(.ethernet))
                    linkBadge("WI-FI", color: p.purple, active: vm.activeLinkTypes.contains(.wifi))
                }
            }

            // Locked v1 Scope Pill
            Text(compact ? "v1 · PLAN ONLY" : "v1 · MONITOR & PLAN ROLES · NO REMOTE-MAC CHANGES")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(p.amber)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(p.amber.opacity(0.10))
                .overlay(Capsule().stroke(p.amber.opacity(0.45), lineWidth: 1))
                .clipShape(Capsule())

            Spacer(minLength: 4)

            if vm.canUndo {
                Button {
                    vm.undoLastRoleChange()
                } label: {
                    Text("Undo")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(p.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(p.card)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.borderStrong, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }

            Button {
                vm.pairErrorMessage = nil
                vm.showAddMacSheet = true
            } label: {
                Text(compact ? "+ Add Mac" : "+ Add Mac (6-Digit Code)")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, compact ? 10 : 12)
                    .padding(.vertical, 5)
                    .background(p.blue)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
        }
    }

    private func linkBadge(_ text: String, color: Color, active: Bool) -> some View {
        Text(text)
            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
            .foregroundStyle(active ? color : vm.palette.textMuted)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(active ? color.opacity(0.14) : Color.clear)
            .overlay(Capsule().stroke(active ? color.opacity(0.6) : vm.palette.border, lineWidth: 1))
            .clipShape(Capsule())
    }
}

private struct IdentifiableRoleAction: Identifiable {
    let id = UUID()
    let action: RolePlanAction
}
