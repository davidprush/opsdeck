import SwiftUI
import OpsDeckCore
import OpsDeckRoles

struct RoleAssignmentBoardPanel: View {
    @Bindable var vm: OpsDeckViewModel
    let m: DeckMetrics
    let padding: CGFloat

    private var nameWidth: CGFloat { m.isTight ? 98 : m.s(140) }

    var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: m.isTight ? 5 : m.s(7)) {
            HStack(spacing: 4) {
                DeckSectionLabel(text: m.isTight ? "ROLE ASSIGNMENT BOARD" : "ROLE ASSIGNMENT BOARD · PLAN BY DRAG", color: p.blue, size: m.f(10.5), isTitle: true)
                Spacer(minLength: 2)
                DeckPill(text: m.isTight ? "PLAN ONLY" : "ROLE PLAN ONLY", color: p.amber, size: m.f(9, floor: 7.5))
            }
            if vm.rolePlan.roles.isEmpty {
                emptyState(p: p)
            } else {
                columnHeaders(p: p)
                matrix(p: p)
                legend(p: p)
            }
            Text(m.isTight
                 ? "Changes the plan only, never a remote Mac. Moves ask [y/n] and can be undone."
                 : "Moves update the role plan only; nothing changes on a remote Mac. Every planned move asks [y/n] and can be undone.")
                .font(.system(size: m.f(10.5, floor: 9.5)))
                .foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
                .padding(.vertical, m.s(5))
                .frame(maxWidth: .infinity, alignment: .leading)
                .deckInset(p)
        }
        .deckPanel(p, padding: padding)
    }

    private func columnHeaders(p: OpsDeckPalette) -> some View {
        HStack(spacing: 3) {
            Color.clear.frame(width: nameWidth, height: 1)
            ForEach(vm.nodes.prefix(4)) { node in
                VStack(spacing: 0) {
                    Text(node.effectiveName)
                        .font(.system(size: m.isTight ? 9 : m.f(12), weight: .semibold))
                        .foregroundStyle(node.isOnline ? p.textPrimary : p.textSecondary)
                        .lineLimit(m.isTight ? 2 : 1)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.75)
                    if !node.isOnline && !m.isTight {
                        Text("(unavailable)")
                            .font(.system(size: m.f(9), design: p.mono))
                            .foregroundStyle(p.textSecondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .dropDestination(for: String.self) { items, _ in
                    guard let roleID = items.first else { return false }
                    return planDrop(roleID: roleID, on: node)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func heldItem(_ roleID: String) -> HeldRoleItem? {
        vm.heldRoles.first { $0.role.id == roleID }
    }

    private func planDrop(roleID: String, on node: FleetNode) -> Bool {
        let current = vm.rolePlan.nodeIDs(for: roleID)
        let held = heldItem(roleID)
        // A role that an online Mac also has moves from that Mac, not from the unavailable one.
        let online = current.first { id in vm.nodes.contains { $0.id == id && $0.isOnline } }
        if let existing = held?.offlineNodeID ?? online ?? current.first, existing != node.id {
            vm.requestRoleAction(held != nil
                ? .moveHeld(roleID: roleID, fromOfflineNodeID: existing, toOnlineNodeID: node.id)
                : .move(roleID: roleID, fromNodeID: existing, toNodeID: node.id))
        } else if !current.contains(node.id) {
            vm.requestRoleAction(.assign(roleID: roleID, toNodeID: node.id))
        }
        return true
    }

    /// Rows stretch to fill the panel. Only a long role list scrolls, inside the matrix.
    private func matrix(p: OpsDeckPalette) -> some View {
        GeometryReader { geo in
            let rowHeight = DeckMetrics.rowHeight(
                available: geo.size.height, count: vm.rolePlan.roles.count, spacing: 0,
                min: m.isTight ? 16 : 18, max: m.s(40)
            )
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(vm.rolePlan.roles) { role in
                        row(role, p: p).frame(height: rowHeight)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func row(_ role: FleetRole, p: OpsDeckPalette) -> some View {
        let assigned = vm.rolePlan.nodeIDs(for: role.id)
        let isHeld = heldItem(role.id) != nil
        return HStack(spacing: 3) {
            HStack(spacing: m.s(6)) {
                Text(role.roleClass.glyph)
                    .font(.system(size: m.f(10)))
                    .foregroundStyle(p.textSecondary)
                Text(role.name)
                    .font(.system(size: m.isTight ? 10 : m.f(12.5), weight: .medium))
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(width: nameWidth, alignment: .leading)
            .draggable(role.id)

            ForEach(vm.nodes.prefix(4)) { node in
                Button {
                    toggle(role: role, node: node, assigned: assigned)
                } label: {
                    marker(isAssigned: assigned.contains(node.id), online: node.isOnline, isHeld: isHeld, p: p)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(p.border.opacity(0.35)).frame(height: 0.5)
        }
    }

    private func toggle(role: FleetRole, node: FleetNode, assigned: [String]) {
        if assigned.contains(node.id) {
            vm.requestRoleAction(.unassign(roleID: role.id, fromNodeID: node.id))
        } else if let held = heldItem(role.id) {
            vm.requestRoleAction(.moveHeld(roleID: role.id, fromOfflineNodeID: held.offlineNodeID, toOnlineNodeID: node.id))
        } else {
            vm.requestRoleAction(.assign(roleID: role.id, toNodeID: node.id))
        }
    }

    @ViewBuilder
    private func marker(isAssigned: Bool, online: Bool, isHeld: Bool, p: OpsDeckPalette) -> some View {
        let size = m.s(11)
        if isAssigned && online {
            Circle().fill(p.green).frame(width: size, height: size)
        } else if isAssigned {
            Circle().stroke(isHeld ? p.amber : p.textSecondary, lineWidth: 1.8).frame(width: size, height: size)
        } else {
            Circle().fill(p.border).frame(width: 4, height: 4)
        }
    }

    /// Lists only the ring colours that the matrix shows.
    private func legend(p: OpsDeckPalette) -> some View {
        let hasHeld = !vm.heldRoles.isEmpty
        let hasShared = vm.nodes.contains { node in
            !node.isOnline && vm.rolePlan.roles(on: node.id).contains { heldItem($0.id) == nil }
        }
        return HStack(spacing: m.s(12)) {
            HStack(spacing: 4) {
                Circle().fill(p.green).frame(width: 7, height: 7)
                Text("assigned").foregroundStyle(p.green)
            }
            if hasHeld {
                HStack(spacing: 4) {
                    Circle().stroke(p.amber, lineWidth: 1.4).frame(width: 7, height: 7)
                    Text(hasShared ? "held" : "held by unavailable Mac").foregroundStyle(p.amber)
                }
            }
            if hasShared {
                HStack(spacing: 4) {
                    Circle().stroke(p.textSecondary, lineWidth: 1.4).frame(width: 7, height: 7)
                    Text("also on unavailable Mac").foregroundStyle(p.textSecondary)
                }
            }
        }
        .font(.system(size: m.f(10), design: p.mono))
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }

    /// Fresh install: explain the role classes and link to the ROLES tab.
    private func emptyState(p: OpsDeckPalette) -> some View {
        VStack(alignment: .leading, spacing: m.s(6)) {
            HStack(spacing: 6) {
                Text("No fleet roles defined yet")
                    .font(.system(size: m.f(13, floor: 10.5), weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 2)
                Button { vm.activeTab = .roles } label: {
                    Text(m.isTight ? "ROLES →" : "Open ROLES Tab →")
                        .font(.system(size: m.f(11.5, floor: 10), weight: .semibold))
                        .foregroundStyle(p.blue)
                        .fixedSize()
                }
                .buttonStyle(.plain)
            }
            VStack(spacing: 0) {
                ForEach(RoleClass.allCases) { roleClass in
                    HStack(spacing: m.s(7)) {
                        Text(roleClass.glyph)
                            .font(.system(size: m.f(10)))
                            .foregroundStyle(p.green)
                            .frame(width: m.s(14))
                        Text(roleClass.displayName)
                            .font(.system(size: m.f(12, floor: 10), weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                            .frame(width: m.s(68), alignment: .leading)
                        Text(m.isTight ? roleClass.shortDescription : roleClass.description)
                            .font(.system(size: m.f(11, floor: 9.5)))
                            .foregroundStyle(p.textSecondary)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                    }
                    .frame(maxHeight: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension RoleClass {
    var shortDescription: String {
        switch self {
        case .service: return "Long-running host"
        case .pinned: return "Stays on one Mac"
        case .client: return "Access endpoint"
        case .capability: return "Hardware or workload"
        case .label: return "Group tag"
        }
    }
}
