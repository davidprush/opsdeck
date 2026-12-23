import SwiftUI
import OpsDeckCore
import OpsDeckRoles

struct AddMacSheet: View {
    @Bindable var vm: OpsDeckViewModel

    var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: 12) {
            Text("ADD MAC (6-DIGIT CODE, SIGNED KEY CHECK)")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(p.blue)

            Text("Open OpsDeck → Settings → Pairing on the other Apple Silicon Mac and enter its address and 6-digit code. Pairing inherits the rest of that Mac's fleet automatically.")
                .font(.system(size: 11))
                .foregroundStyle(p.textSecondary)

            if !vm.discoveredPeers.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("NEARBY DISCOVERED MACS")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(p.textMuted)
                    ForEach(vm.discoveredPeers) { peer in
                        Button {
                            vm.pairHostInput = peer.host
                            vm.pairPortInput = "\(peer.port)"
                        } label: {
                            HStack {
                                Text(peer.displayName)
                                    .foregroundStyle(p.textPrimary)
                                Spacer()
                                Text(peer.linkType.badgeLabel)
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(p.blue)
                            }
                            .padding(6)
                            .background(p.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("HOST OR IP")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(p.textMuted)
                    TextField("macbook-pro.local or IP", text: $vm.pairHostInput)
                        .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("PORT")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(p.textMuted)
                    TextField("47921", text: $vm.pairPortInput)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("6-DIGIT PAIRING CODE")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(p.textMuted)
                TextField("123456", text: $vm.pairCodeInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 16, weight: .bold, design: .monospaced))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("OPTIONAL KEY FINGERPRINT PREFIX")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(p.textMuted)
                TextField("Leave blank to accept the key shown at pairing", text: $vm.pairFingerprintInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
            }

            if let err = vm.pairErrorMessage {
                Text(err)
                    .font(.system(size: 11))
                    .foregroundStyle(p.red)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(p.red.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            HStack {
                Button("Cancel") {
                    vm.showAddMacSheet = false
                }
                Spacer()
                Button {
                    Task { await vm.submitPairMac() }
                } label: {
                    Text(vm.isPairingInFlight ? "Pairing…" : "Link Mac")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(p.blue)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .disabled(vm.isPairingInFlight)
            }
        }
        .padding(18)
        .frame(width: 440)
        .background(p.card)
    }
}

struct RoleConfirmSheet: View {
    @Bindable var vm: OpsDeckViewModel
    let action: RolePlanAction

    var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: 12) {
            Text("CONFIRM ROLE PLAN CHANGE [y/n]")
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundStyle(p.amber)

            Text(action.confirmationTitle(roles: vm.rolePlan.roles, nodes: vm.nodes))
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(p.textPrimary)

            Text(action.confirmationDetail())
                .font(.system(size: 11.5))
                .foregroundStyle(p.textSecondary)

            HStack {
                Button("Cancel [n]") {
                    vm.cancelPendingRoleAction()
                }
                .keyboardShortcut("n", modifiers: [])
                Spacer()
                Button {
                    vm.confirmPendingRoleAction()
                } label: {
                    Text("Confirm Plan Update [y]")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(p.blue)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .keyboardShortcut("y", modifiers: [])
            }
        }
        .padding(18)
        .frame(width: 420)
        .background(p.card)
    }
}

struct PlanRoleMoveSheet: View {
    @Bindable var vm: OpsDeckViewModel
    let sourceNode: FleetNode
    @State private var selectedRoleID: String = ""
    @State private var selectedTargetID: String = ""
    @State private var shareInsteadOfMove: Bool = false

    var body: some View {
        let p = vm.palette
        let nodeRoles = sourceNode.isOnline
            ? vm.rolePlan.roles(on: sourceNode.id)
            : vm.rolePlan.heldOnlyOffline(on: sourceNode.id, in: vm.nodes)
        let targetNodes = vm.nodes.filter { $0.id != sourceNode.id && $0.isOnline }

        VStack(alignment: .leading, spacing: 12) {
            Text(sourceNode.isOnline ? "PLAN ROLE MOVE · \(sourceNode.effectiveName.uppercased())" : "PLAN HELD-ROLE MOVE · \(sourceNode.effectiveName.uppercased())")
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundStyle(sourceNode.isOnline ? p.blue : p.amber)

            if nodeRoles.isEmpty {
                Text(sourceNode.isOnline ? "No roles are currently assigned to \(sourceNode.effectiveName)." : "\(sourceNode.effectiveName) holds no roles.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.textSecondary)
            } else if targetNodes.isEmpty {
                Text("No other online Macs are linked yet. Pair another Mac to plan moves.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.textSecondary)
            } else {
                Picker("Role", selection: $selectedRoleID) {
                    ForEach(nodeRoles) { r in
                        Text("\(r.roleClass.glyph) \(r.name)").tag(r.id)
                    }
                }
                Picker("Destination Mac", selection: $selectedTargetID) {
                    ForEach(targetNodes) { n in
                        Text("\(n.effectiveName) (\(Int(n.telemetry.ramFreeGB.rounded())) GB free)").tag(n.id)
                    }
                }
                if sourceNode.isOnline {
                    Toggle("Share role across both Macs instead of moving", isOn: $shareInsteadOfMove)
                        .font(.system(size: 11))
                }
            }

            HStack {
                Button("Cancel") {
                    vm.planningMoveNode = nil
                }
                Spacer()
                if !nodeRoles.isEmpty && !targetNodes.isEmpty {
                    Button {
                        let roleID = selectedRoleID.isEmpty ? nodeRoles[0].id : selectedRoleID
                        let targetID = selectedTargetID.isEmpty ? targetNodes[0].id : selectedTargetID
                        vm.planningMoveNode = nil
                        if !sourceNode.isOnline {
                            vm.requestRoleAction(.moveHeld(roleID: roleID, fromOfflineNodeID: sourceNode.id, toOnlineNodeID: targetID))
                        } else if shareInsteadOfMove {
                            vm.requestRoleAction(.share(roleID: roleID, additionalNodeID: targetID))
                        } else {
                            vm.requestRoleAction(.move(roleID: roleID, fromNodeID: sourceNode.id, toNodeID: targetID))
                        }
                    } label: {
                        Text("Review & Confirm…")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(sourceNode.isOnline ? p.blue : p.amber)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .onAppear {
            if let firstR = nodeRoles.first { selectedRoleID = firstR.id }
            if let firstT = targetNodes.first { selectedTargetID = firstT.id }
        }
        .padding(18)
        .frame(width: 420)
        .background(p.card)
    }
}

struct RenameLabelSheet: View {
    @Bindable var vm: OpsDeckViewModel
    let node: FleetNode
    @State private var labelText: String = ""

    var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: 12) {
            Text("RENAME LABEL · \(node.displayName.uppercased())")
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundStyle(p.blue)

            TextField("Custom label (leave blank to use default)", text: $labelText)
                .textFieldStyle(.roundedBorder)

            HStack {
                Button("Cancel") { vm.renamingNode = nil }
                Spacer()
                Button {
                    vm.renameNode(node, to: labelText)
                    vm.renamingNode = nil
                } label: {
                    Text("Save Label")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(p.blue)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }
        }
        .onAppear { labelText = node.customLabel ?? "" }
        .padding(18)
        .frame(width: 380)
        .background(p.card)
    }
}

struct RemoveMacConfirmSheet: View {
    @Bindable var vm: OpsDeckViewModel
    let node: FleetNode

    var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: 12) {
            Text("REMOVE FROM FLEET [y/n]")
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundStyle(p.red)

            Text("Remove \(node.effectiveName) from the OpsDeck fleet?")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(p.textPrimary)

            Text("This unenrolls \(node.effectiveName) and syncs the removal to remaining linked Macs. Your local Mac node stays intact.")
                .font(.system(size: 11.5))
                .foregroundStyle(p.textSecondary)

            HStack {
                Button("Cancel [n]") { vm.pendingRemoveNode = nil }
                    .keyboardShortcut("n", modifiers: [])
                Spacer()
                Button {
                    vm.confirmRemoveNode(node)
                } label: {
                    Text("Remove from Fleet [y]")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(p.red)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .keyboardShortcut("y", modifiers: [])
            }
        }
        .padding(18)
        .frame(width: 420)
        .background(p.card)
    }
}

struct ResetFleetConfirmSheet: View {
    @Bindable var vm: OpsDeckViewModel

    var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: 12) {
            Text("RESET LOCAL FLEET [y/n]")
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundStyle(p.red)

            Text("Clear all linked remote Macs, defined roles, and the role plan?")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(p.textPrimary)

            Text("This Mac's own local node and identity are preserved. You can pair Macs again anytime.")
                .font(.system(size: 11.5))
                .foregroundStyle(p.textSecondary)

            HStack {
                Button("Cancel [n]") { vm.pendingResetConfirmation = false }
                    .keyboardShortcut("n", modifiers: [])
                Spacer()
                Button {
                    vm.confirmResetLocalFleet()
                } label: {
                    Text("Reset Local Fleet [y]")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(p.red)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .keyboardShortcut("y", modifiers: [])
            }
        }
        .padding(18)
        .frame(width: 420)
        .background(p.card)
    }
}
