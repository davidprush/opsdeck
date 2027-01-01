import SwiftUI
import AppKit
import OpsDeckCore
import OpsDeckRoles
import OpsDeckNode

struct AddMacSheet: View {
    @Bindable var vm: OpsDeckViewModel

    var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: 12) {
            Text("ADD MAC (6-DIGIT CODE, SIGNED KEY CHECK)")
                .font(.system(size: 11, weight: .bold, design: p.mono))
                .foregroundStyle(p.blue)

            Text("Open OpsDeck → Settings → Pairing on the other Apple Silicon Mac and enter its address and 6-digit code. Pairing inherits the rest of that Mac's fleet automatically.")
                .font(.system(size: 11))
                .foregroundStyle(p.textSecondary)

            if !vm.discoveredPeers.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("NEARBY DISCOVERED MACS")
                        .font(.system(size: 9, weight: .bold, design: p.mono))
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
                                Text(p.chrome(peer.linkType.badgeLabel))
                                    .font(.system(size: 9, design: p.mono))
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
                        .font(.system(size: 9, weight: .bold, design: p.mono))
                        .foregroundStyle(p.textMuted)
                    TextField("example-mac.local, IP, or ordered list", text: $vm.pairHostInput)
                        .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("PORT")
                        .font(.system(size: 9, weight: .bold, design: p.mono))
                        .foregroundStyle(p.textMuted)
                    TextField("47921", text: $vm.pairPortInput)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("6-DIGIT PAIRING CODE")
                    .font(.system(size: 9, weight: .bold, design: p.mono))
                    .foregroundStyle(p.textMuted)
                TextField("123456", text: $vm.pairCodeInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 16, weight: .bold, design: p.mono))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("OPTIONAL KEY FINGERPRINT PREFIX")
                    .font(.system(size: 9, weight: .bold, design: p.mono))
                    .foregroundStyle(p.textMuted)
                TextField("Leave blank to accept the key shown at pairing", text: $vm.pairFingerprintInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
            }

            if let err = vm.pairErrorMessage {
                VStack(alignment: .leading, spacing: 6) {
                    Text(err)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.red)

                    if vm.pairErrorIsTimeout {
                        Text("If the other Mac has macOS Application Firewall enabled, allow OpsDeck on port 47921:")
                            .font(.system(size: 10.5))
                            .foregroundStyle(p.textSecondary)
                        let fwCmd = LaunchDaemon.firewallAllowCommand()
                        HStack(spacing: 6) {
                            Text(fwCmd)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(p.textPrimary)
                                .lineLimit(2)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(fwCmd, forType: .string)
                            }
                            .font(.system(size: 10, weight: .semibold))
                        }
                        .padding(6)
                        .background(p.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(p.red.opacity(0.12))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.red.opacity(0.35), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            HStack {
                Button("Cancel") {
                    vm.showAddMacSheet = false
                }
                Button("Headless Setup…") {
                    vm.showAddMacSheet = false
                    vm.showHeadlessSetupSheet = true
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
        .frame(width: 470)
        .background(ZStack { p.bg.opacity(0.96); p.card })
    }
}

struct HeadlessSetupSheet: View {
    @Bindable var vm: OpsDeckViewModel
    @State private var useLaunchDaemon: Bool = true
    @State private var remoteHost: String = "example-mac.local"
    @State private var remoteUser: String = "admin"
    @State private var doctorReport: DoctorReport? = nil
    @State private var copiedNotice: String? = nil

    var body: some View {
        let p = vm.palette
        let setupCmd = generatedCommand

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("HEADLESS MAC SETUP ASSISTANT")
                    .font(.system(size: 11, weight: .bold, design: p.mono))
                    .foregroundStyle(p.purple)
                Spacer()
                DeckPill(text: useLaunchDaemon ? "BOOT-TIME DAEMON" : "ZERO-ADMIN AGENT", color: useLaunchDaemon ? p.purple : p.blue, size: 9)
            }

            Text("Run OpsDeck without a window on any headless Apple Silicon Mac. Choose boot-time LaunchDaemon (survives unattended reboots) or zero-admin LaunchAgent (starts at login).")
                .font(.system(size: 11))
                .foregroundStyle(p.textSecondary)

            Picker("Startup Mode", selection: $useLaunchDaemon) {
                Text("LaunchDaemon (boot-time, reboot-safe)").tag(true)
                Text("LaunchAgent (zero-admin, at login)").tag(false)
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("HEADLESS MAC HOSTNAME")
                        .font(.system(size: 9, weight: .bold, design: p.mono))
                        .foregroundStyle(p.textMuted)
                    TextField("example-mac.local", text: $remoteHost)
                        .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("SSH USER")
                        .font(.system(size: 9, weight: .bold, design: p.mono))
                        .foregroundStyle(p.textMuted)
                    TextField("admin", text: $remoteUser)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 110)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("GENERIC ANY-MAC SETUP & FIREWALL COMMAND")
                        .font(.system(size: 9, weight: .bold, design: p.mono))
                        .foregroundStyle(p.textMuted)
                    Spacer()
                    if let copiedNotice {
                        Text(copiedNotice)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(p.green)
                    }
                    Button("Copy Command") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(setupCmd, forType: .string)
                        copiedNotice = "Copied"
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                }
                Text(setupCmd)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(p.textPrimary)
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(p.surface)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("LOCAL DIAGNOSTICS (OPSDECKCTL DOCTOR)")
                        .font(.system(size: 9, weight: .bold, design: p.mono))
                        .foregroundStyle(p.textMuted)
                    Spacer()
                    Button("Run Doctor") {
                        doctorReport = vm.runLocalDoctor()
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                }

                if let report = doctorReport {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(report.checks) { check in
                            HStack(alignment: .top, spacing: 6) {
                                Text(check.status == .pass ? "PASS" : (check.status == .warn ? "WARN" : "FAIL"))
                                    .font(.system(size: 9, weight: .bold, design: p.mono))
                                    .foregroundStyle(check.status == .pass ? p.green : (check.status == .warn ? p.amber : p.red))
                                    .frame(width: 34, alignment: .leading)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(check.name): \(check.summary)")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(p.textPrimary)
                                    if let rem = check.remediation {
                                        Text(rem)
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .foregroundStyle(p.textSecondary)
                                    }
                                }
                            }
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(p.surface)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                } else {
                    Text("Click Run Doctor to inspect listener port 47921, macOS Application Firewall (socketfilterfw), code signature, and active interfaces.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(p.textSecondary)
                }
            }

            HStack {
                Spacer()
                Button {
                    vm.showHeadlessSetupSheet = false
                } label: {
                    Text("Done")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .background(p.blue)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .frame(width: 560)
        .background(ZStack { p.bg.opacity(0.96); p.card })
        .onAppear {
            if doctorReport == nil {
                doctorReport = vm.runLocalDoctor()
            }
        }
    }

    private var generatedCommand: String {
        let host = remoteHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "example-mac.local" : remoteHost
        let user = remoteUser.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "admin" : remoteUser
        let ctl = "/Applications/OpsDeck.app/Contents/MacOS/opsdeckctl"
        let startCmd = useLaunchDaemon
            ? "sudo \(ctl) daemon install --user \(user)"
            : "\(ctl) agent install"
        let fwCmd = LaunchDaemon.firewallAllowCommand(binaryPath: ctl)
        return """
        ssh \(user)@\(host) '\(startCmd) && \(fwCmd) && \(ctl) doctor && \(ctl) pair'
        """
    }
}

struct RoleConfirmSheet: View {
    @Bindable var vm: OpsDeckViewModel
    let action: RolePlanAction

    var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: 12) {
            Text("CONFIRM ROLE PLAN CHANGE [y/n]")
                .font(.system(size: 10.5, weight: .bold, design: p.mono))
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
                .font(.system(size: 10.5, weight: .bold, design: p.mono))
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
                .font(.system(size: 10.5, weight: .bold, design: p.mono))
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
                .font(.system(size: 10.5, weight: .bold, design: p.mono))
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
                .font(.system(size: 10.5, weight: .bold, design: p.mono))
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


struct EditAddressesSheet: View {
    @Bindable var vm: OpsDeckViewModel
    let node: FleetNode
    @State private var addressText: String = ""

    var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: 12) {
            Text("EDIT ADDRESSES · \(node.effectiveName.uppercased())")
                .font(.system(size: 10.5, weight: .bold, design: p.mono))
                .foregroundStyle(p.blue)

            Text("One address per line, in the order to try. Examples: 169.254.10.20, 192.0.2.10, example-mac.local, mac-a.example.ts.net.")
                .font(.system(size: 11))
                .foregroundStyle(p.textSecondary)

            TextEditor(text: $addressText)
                .font(.system(size: 12, design: p.mono))
                .frame(minHeight: 110)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: 1))

            HStack {
                Button("Cancel") { vm.editingAddressesNode = nil }
                Spacer()
                Button {
                    let ordered = PeerAddressing.parseOrderedList(addressText.replacingOccurrences(of: "\n", with: ","))
                    vm.setOrderedAddresses(ordered, for: node.id)
                    vm.editingAddressesNode = nil
                } label: {
                    Text("Save Order")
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
        .onAppear {
            addressText = vm.orderedAddresses(for: node.id).joined(separator: "\n")
        }
        .padding(18)
        .frame(width: 420)
        .background(ZStack { p.bg.opacity(0.96); p.card })
    }
}
