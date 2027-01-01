import SwiftUI
import OpsDeckCore
import OpsDeckRoles
import OpsDeckHealth

public struct OpsDeckRootView: View {
    @Bindable public var vm: OpsDeckViewModel
    public let inlineSheetsForSnapshot: Bool

    public init(vm: OpsDeckViewModel, inlineSheetsForSnapshot: Bool = false) {
        self.vm = vm
        self.inlineSheetsForSnapshot = inlineSheetsForSnapshot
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
                        if let inspected = vm.inspectedNode {
                            SystemInspectorView(vm: vm, node: inspected)
                        } else {
                            FleetTabView(vm: vm, compact: compact)
                        }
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
            .background {
                if p.isMac {
                    if inlineSheetsForSnapshot {
                        ZStack {
                            LinearGradient(
                                colors: vm.resolvedTheme == .light
                                    ? [Color(hex: 0xdce7f5), Color(hex: 0xebe6f2), Color(hex: 0xdde8ef)]
                                    : [Color(hex: 0x101826), Color(hex: 0x1a1524), Color(hex: 0x121c22)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            p.bg.opacity(vm.resolvedTheme == .light ? 0.72 : 0.62)
                        }
                    } else {
                        Color.clear
                    }
                } else {
                    p.bg
                }
            }
            .overlay {
                if inlineSheetsForSnapshot && (vm.showAddMacSheet || vm.showHeadlessSetupSheet) {
                    ZStack {
                        Color.black.opacity(vm.resolvedTheme == .light ? 0.25 : 0.45)
                        Group {
                            if vm.showAddMacSheet {
                                AddMacSheet(vm: vm)
                            } else if vm.showHeadlessSetupSheet {
                                HeadlessSetupSheet(vm: vm)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(p.borderStrong, lineWidth: 1))
                        .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
                    }
                }
            }
        }
        // The macOS looks blend the title bar into the window. The HUD looks keep the standard one.
        .containerBackground(for: .window) {
            if p.isMac {
                ZStack {
                    MacBackdrop()
                    p.bg.opacity(vm.resolvedTheme == .light ? 0.7 : 0.55)
                }
            } else {
                Color(nsColor: .windowBackgroundColor)
            }
        }
        .toolbarBackgroundVisibility(p.isMac ? .hidden : .automatic, for: .windowToolbar)
        .preferredColorScheme(vm.resolvedTheme == .light ? .light : .dark)
        .sheet(isPresented: Binding(get: { !inlineSheetsForSnapshot && vm.showAddMacSheet }, set: { vm.showAddMacSheet = $0 })) {
            AddMacSheet(vm: vm)
        }
        .sheet(isPresented: Binding(get: { !inlineSheetsForSnapshot && vm.showHeadlessSetupSheet }, set: { vm.showHeadlessSetupSheet = $0 })) {
            HeadlessSetupSheet(vm: vm)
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
        .sheet(item: $vm.editingAddressesNode) { node in
            EditAddressesSheet(vm: vm, node: node)
        }
        .sheet(item: $vm.pendingRemoveNode) { node in
            RemoveMacConfirmSheet(vm: vm, node: node)
        }
        .sheet(isPresented: $vm.pendingResetConfirmation) {
            ResetFleetConfirmSheet(vm: vm)
        }
        .environment(\.deckIsMac, p.isMac)
    }

    @ViewBuilder
    private func headerBar(p: OpsDeckPalette, compact: Bool) -> some View {
        let tabsView = HStack(spacing: p.isMac ? 2 : compact ? 10 : 18) {
            ForEach(OpsDeckTab.allCases) { tab in
                Button {
                    if vm.inspectedNodeID != nil {
                        vm.closeInspector()
                    }
                    vm.activeTab = tab
                } label: {
                    if p.isMac {
                        Text(p.chrome(tab.rawValue))
                            .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
                            .foregroundStyle(vm.activeTab == tab ? .white : p.textPrimary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(vm.activeTab == tab ? p.blue : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    } else { VStack(spacing: 4) {
                        Text(tab.rawValue)
                            .font(.system(size: compact ? 10.5 : 11.5, weight: vm.activeTab == tab ? .bold : .semibold, design: p.mono))
                            .foregroundStyle(vm.activeTab == tab ? p.blue : p.textSecondary)
                        Rectangle()
                            .fill(vm.activeTab == tab ? p.blue : Color.clear)
                            .frame(height: 2)
                    } }
                }
                .buttonStyle(.plain)
            }
        }

        if compact {
            HStack(alignment: .center, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    if p.isMac {
                        Image(nsImage: NSApplication.shared.applicationIconImage)
                            .resizable()
                            .frame(width: 28, height: 28)
                            .accessibilityHidden(true)
                    }
                    Text("OpsDeck")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                }
                Spacer(minLength: 4)
                tabsView
                Spacer(minLength: 4)
            }
        } else {
            ZStack(alignment: .center) {
                HStack(alignment: .center, spacing: 12) {
                    HStack(alignment: .center, spacing: 10) {
                        if p.isMac {
                            Image(nsImage: NSApplication.shared.applicationIconImage)
                                .resizable()
                                .frame(width: 34, height: 34)
                                .accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            if !p.isMac { HStack(spacing: 6) {
                                Text("FLEET OPERATIONS")
                                    .font(.system(size: 9, weight: .semibold, design: p.mono))
                                    .foregroundStyle(p.blue)
                                Text("·")
                                    .font(.system(size: 9, design: p.mono))
                                    .foregroundStyle(p.textMuted)
                                Text("NATIVE")
                                    .font(.system(size: 9, weight: .semibold, design: p.mono))
                                    .foregroundStyle(p.cyan)
                            } }
                            Text("OpsDeck")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(p.textPrimary)
                            Text("Fleet roles · monitor & plan · health & alerts")
                                .font(.system(size: 10.5))
                                .foregroundStyle(p.textSecondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 12)

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(p.chrome("FLEET · \(vm.nodes.count) LINKED"))
                            .font(.system(size: 9.5, weight: .semibold, design: p.mono))
                            .foregroundStyle(p.textSecondary)
                        Text("\(vm.onlineCount) of \(vm.nodes.count) online · last check just now")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(p.textPrimary)
                    }
                }
                tabsView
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
                Text(p.chrome(banner.label))
                    .lineLimit(1)
                    .fixedSize()
                    .font(.system(size: 9.5, weight: .bold, design: p.mono))
                    .foregroundStyle(bannerColor)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(bannerColor.opacity(0.12))
            .overlay(Capsule().stroke(bannerColor.opacity(0.55), lineWidth: 1))
            .clipShape(Capsule())

            // Roles count pill
            HStack(spacing: 5) {
                Text(p.chrome("ROLES"))
                    .font(.system(size: 9, weight: .bold, design: p.mono))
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
                    Text(p.chrome("LINKS"))
                        .font(.system(size: 9, weight: .bold, design: p.mono))
                        .foregroundStyle(p.textMuted)
                        .padding(.trailing, 2)
                    linkBadge("THUNDERBOLT", color: p.blue, active: vm.activeLinkTypes.contains(.thunderbolt))
                    linkBadge("ETHERNET", color: p.amber, active: vm.activeLinkTypes.contains(.ethernet))
                    linkBadge("WI-FI", color: p.purple, active: vm.activeLinkTypes.contains(.wifi))
                    if vm.activeLinkTypes.contains(.tailscale) || vm.nodes.contains(where: { !$0.isLocal && $0.linkType == .tailscale }) {
                        linkBadge("TAILSCALE", color: p.blue, active: true)
                    }
                }
            }

            // Locked v1 Scope Pill
            Text(p.chrome(compact ? "v1 · PLAN ONLY" : "v1 · MONITOR & PLAN ROLES · NO REMOTE-MAC CHANGES"))
                .font(.system(size: 9, weight: .bold, design: p.mono))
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
                        .font(.system(size: 10, weight: .semibold, design: p.mono))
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
        Text(vm.palette.chrome(text))
            .font(.system(size: 8.5, weight: .bold, design: vm.palette.mono))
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
