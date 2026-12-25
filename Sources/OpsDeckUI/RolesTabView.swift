import SwiftUI
import OpsDeckCore
import OpsDeckRoles

public struct RolesTabView: View {
    @Bindable public var vm: OpsDeckViewModel
    @State private var newRoleName: String = ""
    @State private var newRoleClass: RoleClass = .service
    @State private var newRoleNotes: String = ""
    @State private var mergeSourceID: String = ""
    @State private var mergeTargetID: String = ""

    public init(vm: OpsDeckViewModel) {
        self.vm = vm
    }

    public var body: some View {
        GeometryReader { geo in
            let m = DeckMetrics(contentSize: geo.size)
            let gap: CGFloat = m.isTight ? 8 : 10
            let leftWidth = min(m.s(370), geo.size.width * 0.34).rounded()
            HStack(spacing: gap) {
                VStack(spacing: gap) {
                    definePanel(m: m)
                    mergePanel(m: m)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: leftWidth)
                roleList(m: m)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    // MARK: Define

    private var trimmedName: String { newRoleName.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func definePanel(m: DeckMetrics) -> some View {
        let p = vm.palette
        return VStack(alignment: .leading, spacing: m.s(9)) {
            DeckSectionLabel(text: "DEFINE FLEET ROLE", color: p.blue, size: m.f(11), isTitle: true)
            TextField("Role name (e.g. Library host)", text: $newRoleName)
                .textFieldStyle(.roundedBorder)
            DeckSectionLabel(text: "ROLE CLASS", color: p.textSecondary, size: m.f(10))
            VStack(spacing: m.s(6)) {
                ForEach(RoleClass.allCases) { roleClass in classRow(roleClass, m: m, p: p) }
            }
            .frame(maxHeight: .infinity)
            TextField("Optional notes", text: $newRoleNotes)
                .textFieldStyle(.roundedBorder)
            DeckButton(title: "+ Define Role", foreground: .white, fill: p.blue, stroke: p.blue, size: m.f(12.5), height: m.s(32)) {
                vm.defineRole(name: newRoleName, roleClass: newRoleClass, notes: newRoleNotes)
                newRoleName = ""
                newRoleNotes = ""
            }
            .disabled(trimmedName.isEmpty)
            .opacity(trimmedName.isEmpty ? 0.55 : 1)
        }
        .deckPanel(p, padding: m.isTight ? 10 : m.s(13))
    }

    private func classRow(_ roleClass: RoleClass, m: DeckMetrics, p: OpsDeckPalette) -> some View {
        let selected = roleClass == newRoleClass
        return Button { newRoleClass = roleClass } label: {
            HStack(spacing: m.s(9)) {
                Text(roleClass.glyph)
                    .font(.system(size: m.f(12)))
                    .foregroundStyle(selected ? p.blue : p.textSecondary)
                    .frame(width: m.s(16))
                VStack(alignment: .leading, spacing: 1) {
                    Text(roleClass.displayName)
                        .font(.system(size: m.f(12.5, floor: 10.5), weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                    Text(m.isTight ? roleClass.shortDescription : roleClass.description)
                        .font(.system(size: m.f(10.5, floor: 9.5)))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, m.s(9))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(selected ? p.blue.opacity(0.14) : p.surface)
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(selected ? p.blue.opacity(0.7) : p.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Merge

    private func mergePanel(m: DeckMetrics) -> some View {
        let p = vm.palette
        let ready = !mergeSourceID.isEmpty && !mergeTargetID.isEmpty && mergeSourceID != mergeTargetID
        return VStack(alignment: .leading, spacing: m.s(8)) {
            DeckSectionLabel(text: "MERGE TWO ROLES (PLAN ONLY)", color: p.amber, size: m.f(11), isTitle: true)
            if vm.rolePlan.roles.count < 2 {
                Text("Define at least 2 roles to merge them.")
                    .font(.system(size: m.f(12, floor: 10.5)))
                    .foregroundStyle(p.textSecondary)
            } else {
                mergePicker("Source", placeholder: "Select role…", selection: $mergeSourceID, m: m, p: p)
                mergePicker("Into", placeholder: "Select target…", selection: $mergeTargetID, m: m, p: p)
                DeckButton(title: "Plan Role Merge…", foreground: p.amber, fill: p.amber.opacity(0.14), stroke: p.amber.opacity(0.55), size: m.f(12), height: m.s(30)) {
                    vm.requestRoleAction(.merge(sourceRoleID: mergeSourceID, intoRoleID: mergeTargetID))
                }
                .disabled(!ready)
                .opacity(ready ? 1 : 0.6)
            }
        }
        .padding(m.isTight ? 10 : m.s(13))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(p.card)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func mergePicker(_ title: String, placeholder: String, selection: Binding<String>, m: DeckMetrics, p: OpsDeckPalette) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: m.f(12, floor: 10.5)))
                .foregroundStyle(p.textPrimary)
                .frame(width: m.s(48), alignment: .leading)
            Picker(title, selection: selection) {
                Text(placeholder).tag("")
                ForEach(vm.rolePlan.roles) { role in
                    Text("\(role.roleClass.glyph) \(role.name)").tag(role.id)
                }
            }
            .labelsHidden()
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Defined roles

    private func roleList(m: DeckMetrics) -> some View {
        let p = vm.palette
        return VStack(alignment: .leading, spacing: m.s(9)) {
            HStack(spacing: 6) {
                DeckSectionLabel(text: "DEFINED FLEET ROLES (\(vm.rolePlan.roles.count))", color: p.blue, size: m.f(11), isTitle: true)
                Spacer(minLength: 4)
                Text(m.isTight ? "Plan only · [y/n] · undoable" : "Updates shared role plan only · [y/n] confirmed · undoable")
                    .font(.system(size: m.f(10.5, floor: 9.5), design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            if vm.rolePlan.roles.isEmpty {
                VStack(spacing: m.s(8)) {
                    Text("No roles defined yet")
                        .font(.system(size: m.f(16), weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                    Text("Name a role, choose its class, then select + Define Role. It appears here with a button for each Mac.")
                        .font(.system(size: m.f(13, floor: 11)))
                        .foregroundStyle(p.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: m.s(400))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .deckInset(p)
            } else {
                GeometryReader { geo in
                    let gap = m.s(7)
                    let rowHeight = DeckMetrics.rowHeight(
                        available: geo.size.height, count: vm.rolePlan.roles.count, spacing: gap,
                        min: m.s(48), max: m.s(110)
                    )
                    ScrollView(.vertical) {
                        VStack(spacing: gap) {
                            ForEach(vm.rolePlan.roles) { role in
                                roleRow(role, m: m, p: p).frame(height: rowHeight)
                            }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
        }
        .deckPanel(p, padding: m.isTight ? 10 : m.s(13))
    }

    private func roleRow(_ role: FleetRole, m: DeckMetrics, p: OpsDeckPalette) -> some View {
        let assignedIDs = vm.rolePlan.nodeIDs(for: role.id)
        return HStack(spacing: m.s(10)) {
            Text(role.roleClass.glyph)
                .font(.system(size: m.f(15)))
                .foregroundStyle(p.green)
                .frame(width: m.s(18))
            VStack(alignment: .leading, spacing: m.s(3)) {
                HStack(spacing: 6) {
                    Text(role.name)
                        .font(.system(size: m.f(14.5, floor: 12), weight: .bold))
                        .foregroundStyle(p.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    DeckPill(text: role.roleClass.displayName.uppercased(), color: role.isPinnedClass ? p.amber : p.textSecondary, size: m.f(9, floor: 7.5))
                }
                Text(role.notes.isEmpty ? (m.isTight ? role.roleClass.shortDescription : role.roleClass.description) : role.notes)
                    .font(.system(size: m.f(11.5, floor: 10)))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(m.isTight ? 1 : 2)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 4)
            HStack(spacing: m.s(6)) {
                ForEach(vm.nodes) { node in assignmentPill(role: role, node: node, assignedIDs: assignedIDs, m: m, p: p) }
                DeckButton(title: "Delete", foreground: p.red, fill: p.red.opacity(0.1), stroke: p.red.opacity(0.35),
                           size: m.f(11.5, floor: 10), height: m.s(28), fillsWidth: false) {
                    vm.deleteRole(roleID: role.id)
                }
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, m.s(12))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .deckInset(p)
    }

    private func assignmentPill(role: FleetRole, node: FleetNode, assignedIDs: [String], m: DeckMetrics, p: OpsDeckPalette) -> some View {
        let isOn = assignedIDs.contains(node.id)
        let tone = node.isOnline ? p.green : p.amber
        return DeckButton(
            title: node.effectiveName,
            foreground: isOn ? tone : p.textSecondary,
            fill: isOn ? tone.opacity(0.14) : p.card,
            stroke: isOn ? tone.opacity(0.55) : p.border,
            size: m.f(11.5, floor: 10), height: m.s(28), fillsWidth: false
        ) {
            if isOn {
                vm.requestRoleAction(.unassign(roleID: role.id, fromNodeID: node.id))
            } else {
                vm.requestRoleAction(assignedIDs.isEmpty
                    ? .assign(roleID: role.id, toNodeID: node.id)
                    : .share(roleID: role.id, additionalNodeID: node.id))
            }
        }
    }
}
