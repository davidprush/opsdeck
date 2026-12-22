import SwiftUI
import OpsDeckCore
import OpsDeckRoles
import OpsDeckHealth

public struct FleetTabView: View {
    @Bindable public var vm: OpsDeckViewModel
    public let compact: Bool

    public init(vm: OpsDeckViewModel, compact: Bool) {
        self.vm = vm
        self.compact = compact
    }

    public var body: some View {
        let spacing: CGFloat = compact ? 8 : 10
        GeometryReader { geo in
            let availH = max(200, geo.size.height - spacing)
            let topH = compact ? availH * 0.46 : availH * 0.51
            let bottomH = availH - topH
            VStack(spacing: spacing) {
                topCardsRow
                    .frame(width: geo.size.width, height: topH, alignment: .top)

                bottomPanelsRow(width: geo.size.width, height: bottomH)
                    .frame(width: geo.size.width, height: bottomH, alignment: .top)
            }
        }
    }

    @ViewBuilder
    private var topCardsRow: some View {
        let p = vm.palette
        if vm.nodes.count == 1, let onlyNode = vm.nodes.first {
            HStack(spacing: 10) {
                MacFleetCardView(vm: vm, node: onlyNode, compact: compact)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Clean fresh-install pairing prompt card so single-Mac view fills neatly without empty band
                VStack(alignment: .leading, spacing: 10) {
                    Text("LINK ADDITIONAL MACS")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(p.blue)
                    Text("OpsDeck ships with no built-in fleet. Pair any Apple Silicon Mac over Thunderbolt, Ethernet, or Wi-Fi using a 6-digit TLS-pinned code.")
                        .font(.system(size: 12))
                        .foregroundStyle(p.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("THIS MAC'S 6-DIGIT CODE")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(p.textMuted)
                            Text(vm.localPairingCode)
                                .font(.system(size: 20, weight: .bold, design: .monospaced))
                                .foregroundStyle(p.textPrimary)
                        }
                        Spacer()
                        Button {
                            vm.showAddMacSheet = true
                        } label: {
                            Text("+ Add Mac (6-Digit Code)")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(p.blue)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(10)
                    .background(p.surface)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                    Text("TLS Fingerprint: \(vm.localIdentity.formattedFingerprint)")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(p.textMuted)
                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(p.card)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.border, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        } else {
            HStack(spacing: compact ? 8 : 10) {
                ForEach(vm.nodes.prefix(4)) { node in
                    MacFleetCardView(vm: vm, node: node, compact: compact)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    @ViewBuilder
    private func bottomPanelsRow(width: CGFloat, height: CGFloat) -> some View {
        if compact {
            HStack(spacing: 8) {
                RoleAssignmentBoardPanel(vm: vm, compact: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                VStack(spacing: 8) {
                    HealthAndAlertsPanel(vm: vm, compact: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    HStack(spacing: 8) {
                        AssistantPanel(vm: vm, compact: true)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        ChangesEventsPanel(vm: vm, compact: true)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: width, height: height)
        } else {
            let totalW = max(600, width - 30)
            HStack(spacing: 10) {
                RoleAssignmentBoardPanel(vm: vm, compact: false)
                    .frame(width: totalW * 0.36, height: height)
                HealthAndAlertsPanel(vm: vm, compact: false)
                    .frame(width: totalW * 0.23, height: height)
                AssistantPanel(vm: vm, compact: false)
                    .frame(width: totalW * 0.22, height: height)
                ChangesEventsPanel(vm: vm, compact: false)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: width, height: height)
        }
    }
}

// MARK: - Fleet Mac Card

struct MacFleetCardView: View {
    @Bindable var vm: OpsDeckViewModel
    let node: FleetNode
    let compact: Bool

    var body: some View {
        let p = vm.palette
        let online = node.isOnline
        let assignedRoles = vm.rolePlan.roles(on: node.id)
        let cardStroke = node.isLocal ? p.blue.opacity(0.85) : (online ? p.border : p.border.opacity(0.65))

        VStack(alignment: .leading, spacing: compact ? 5 : 7) {
            // Card Header
            HStack(alignment: .center, spacing: 8) {
                Text(node.monogram)
                    .font(.system(size: compact ? 10 : 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(online ? p.blue : p.textMuted)
                    .frame(width: compact ? 24 : 28, height: compact ? 24 : 28)
                    .background(online ? p.blue.opacity(0.14) : p.surface)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(online ? p.blue.opacity(0.4) : p.border, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(node.effectiveName)
                            .font(.system(size: compact ? 12.5 : 14, weight: .bold))
                            .foregroundStyle(online ? p.textPrimary : p.textMuted)
                            .lineLimit(1)
                        if node.isLocal {
                            Text("THIS MAC")
                                .font(.system(size: 8, weight: .bold, design: .monospaced))
                                .foregroundStyle(p.blue)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(p.blue.opacity(0.16))
                                .overlay(Capsule().stroke(p.blue.opacity(0.5), lineWidth: 0.8))
                                .clipShape(Capsule())
                        }
                    }
                    Text(node.coreSummary.isEmpty ? node.chipName : node.coreSummary)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                let health = HealthEvaluator.evaluateNode(node, rolePlan: vm.rolePlan)
                let badgeColor: Color = {
                    switch health.level {
                    case .healthy: return p.green
                    case .watch: return p.amber
                    case .degraded: return p.red
                    case .unavailable: return p.textMuted
                    }
                }()
                Text(health.level.rawValue)
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(badgeColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(badgeColor.opacity(0.12))
                    .overlay(Capsule().stroke(badgeColor.opacity(0.55), lineWidth: 1))
                    .clipShape(Capsule())
            }

            // Link + Uptime line
            HStack(spacing: 6) {
                Text(online ? node.linkType.viaLabel : node.linkType.lastViaLabel)
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(online ? p.blue : p.textMuted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(online ? p.blue.opacity(0.12) : p.surface)
                    .overlay(Capsule().stroke(online ? p.blue.opacity(0.5) : p.border, lineWidth: 0.8))
                    .clipShape(Capsule())

                if !node.linkDetail.isEmpty {
                    Text(node.linkDetail)
                        .font(.system(size: 9.5))
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text(online ? node.telemetry.uptimeFormatted : "last seen \(node.lastSeenLabel())")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(p.textMuted)
                    .lineLimit(1)
            }

            if !node.hardwareSummary.isEmpty && !compact {
                Text(node.hardwareSummary)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(p.textMuted)
                    .lineLimit(1)
            }

            // Metrics bars (CPU / RAM / SWAP / GPU)
            VStack(spacing: compact ? 3 : 4) {
                metricBar(
                    label: "CPU",
                    ratio: online ? node.telemetry.cpuPercent / 100.0 : 0,
                    value: online ? "\(Int(node.telemetry.cpuPercent.rounded()))%" : "—",
                    color: p.blue,
                    online: online
                )
                metricBar(
                    label: "RAM",
                    ratio: online ? node.telemetry.ramUsageRatio : 0,
                    value: online ? "\(Int(node.telemetry.ramUsedGB.rounded())) / \(Int(node.telemetry.ramTotalGB.rounded())) GB" : "—",
                    color: p.blue,
                    online: online
                )
                metricBar(
                    label: "SWAP",
                    ratio: online ? node.telemetry.swapUsageRatio : 0,
                    value: online ? formatSwap(node.telemetry.swapUsedGB) : "—",
                    color: node.telemetry.swapUsedGB >= 0.15 ? p.amber : p.blue,
                    online: online
                )
                metricBar(
                    label: "GPU",
                    ratio: online ? node.telemetry.gpuPercent / 100.0 : 0,
                    value: online ? "\(Int(node.telemetry.gpuPercent.rounded()))%" : "—",
                    color: p.purple,
                    online: online
                )
            }

            // Roles section
            HStack {
                Text(online
                     ? "FLEET ROLES · \(assignedRoles.count) ASSIGNED"
                     : "FLEET ROLES · HELD · REASSIGNABLE")
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(online ? p.textMuted : p.amber.opacity(0.85))
                Spacer()
            }
            .padding(.top, 2)

            if assignedRoles.isEmpty {
                Text(online ? "No roles assigned yet" : "No roles held")
                    .font(.system(size: 10))
                    .foregroundStyle(p.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            } else {
                let cols = [GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5)]
                LazyVGrid(columns: cols, spacing: 5) {
                    ForEach(assignedRoles.prefix(6)) { role in
                        HStack(spacing: 4) {
                            Text(online ? role.roleClass.glyph : "▲")
                                .font(.system(size: 9))
                                .foregroundStyle(online ? p.green : p.textMuted)
                            Text(role.name)
                                .font(.system(size: compact ? 9.5 : 10, weight: .medium))
                                .foregroundStyle(online ? p.textPrimary : p.textMuted)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            if !online {
                                Text("held")
                                    .font(.system(size: 7.5, design: .monospaced))
                                    .foregroundStyle(p.textMuted)
                            } else if role.isPinnedClass {
                                Text("PINNED")
                                    .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(p.amber)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(p.surface)
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(p.border, lineWidth: 0.8))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                }
            }

            if !online {
                Text("Greyed, not blocking: the app keeps running, and its \(assignedRoles.count) held \(assignedRoles.count == 1 ? "role" : "roles") can move.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(p.amber.opacity(0.9))
                    .lineLimit(2)
            }

            Spacer(minLength: 0)

            // Bottom action buttons
            HStack(spacing: 6) {
                if online {
                    Button {
                        vm.planningMoveNode = node
                    } label: {
                        Text(compact ? "Move…" : "Plan Role Move…")
                            .font(.system(size: compact ? 9.5 : 10, weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(p.surface)
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(p.borderStrong, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)

                    Button {
                        vm.renamingNode = node
                    } label: {
                        Text(compact ? "Rename…" : "Rename Label…")
                            .font(.system(size: compact ? 9.5 : 10, weight: .semibold))
                            .foregroundStyle(p.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(p.surface)
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(p.border, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        vm.planningMoveNode = node
                    } label: {
                        Text("Plan Held-Role Move…")
                            .font(.system(size: compact ? 9.5 : 10, weight: .bold))
                            .foregroundStyle(p.amber)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(p.amber.opacity(0.14))
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(p.amber.opacity(0.6), lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    if !node.isLocal {
                        vm.pendingRemoveNode = node
                    }
                } label: {
                    Text(compact ? "Remove…" : "Remove from Fleet…")
                        .font(.system(size: compact ? 9.5 : 10, weight: .semibold))
                        .foregroundStyle(node.isLocal ? p.textMuted : p.red)
                        .padding(.horizontal, compact ? 6 : 8)
                        .padding(.vertical, 5)
                        .background(node.isLocal ? p.surface.opacity(0.5) : p.red.opacity(0.10))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(node.isLocal ? p.border : p.red.opacity(0.45), lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .disabled(node.isLocal)
            }
        }
        .padding(compact ? 9 : 12)
        .background(online ? p.card : p.cardDim)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(cardStroke, lineWidth: node.isLocal ? 1.5 : 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .opacity(online ? 1.0 : 0.88)
    }

    private func metricBar(label: String, ratio: Double, value: String, color: Color, online: Bool) -> some View {
        let p = vm.palette
        return HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(p.textMuted)
                .frame(width: 30, alignment: .leading)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(p.surface)
                    if online && ratio > 0 {
                        Capsule()
                            .fill(color)
                            .frame(width: max(3, geo.size.width * min(1, max(0, ratio))))
                    }
                }
            }
            .frame(height: 5)

            Text(value)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(online ? p.textSecondary : p.textMuted)
                .frame(width: compact ? 74 : 80, alignment: .trailing)
                .lineLimit(1)
        }
    }

    private func formatSwap(_ gb: Double) -> String {
        if gb < 0.05 { return "0 MB" }
        if gb < 1.0 { return String(format: "%.1f GB", gb) }
        return String(format: "%.1f GB", gb)
    }
}

// MARK: - Bottom Panel 1: Role Assignment Board

struct RoleAssignmentBoardPanel: View {
    @Bindable var vm: OpsDeckViewModel
    let compact: Bool

    var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("ROLE ASSIGNMENT BOARD · PLAN BY DRAG")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(p.blue)
                    .lineLimit(1)
                Spacer()
                Text("ROLE PLAN ONLY")
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundStyle(p.amber)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(p.amber.opacity(0.12))
                    .overlay(Capsule().stroke(p.amber.opacity(0.55), lineWidth: 0.8))
                    .clipShape(Capsule())
            }

            if vm.rolePlan.roles.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No fleet roles defined yet.")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.textSecondary)
                    Text("Define user roles in the ROLES tab (service, pinned, client, capability, label). Drag roles onto Macs here to plan moves.")
                        .font(.system(size: 10))
                        .foregroundStyle(p.textMuted)
                    Button {
                        vm.activeTab = .roles
                    } label: {
                        Text("Open ROLES Tab →")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(p.blue)
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                // Column headers
                HStack(spacing: 4) {
                    Text("")
                        .frame(width: compact ? 102 : 122, alignment: .leading)
                    ForEach(vm.nodes.prefix(4)) { node in
                        VStack(spacing: 1) {
                            Text(node.effectiveName)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(node.isOnline ? p.textPrimary : p.textMuted)
                                .lineLimit(1)
                            if !node.isOnline {
                                Text("(unavailable)")
                                    .font(.system(size: 7.5, design: .monospaced))
                                    .foregroundStyle(p.textMuted)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .dropDestination(for: String.self) { items, _ in
                            guard let roleID = items.first else { return false }
                            let current = vm.rolePlan.nodeIDs(for: roleID)
                            if let existing = current.first, existing != node.id {
                                let fromOffline = vm.nodes.first(where: { $0.id == existing })?.isOnline == false
                                vm.requestRoleAction(fromOffline
                                    ? .moveHeld(roleID: roleID, fromOfflineNodeID: existing, toOnlineNodeID: node.id)
                                    : .move(roleID: roleID, fromNodeID: existing, toNodeID: node.id))
                            } else if !current.contains(node.id) {
                                vm.requestRoleAction(.assign(roleID: roleID, toNodeID: node.id))
                            }
                            return true
                        }
                    }
                }

                // Bounded scroll inside matrix only
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: compact ? 4 : 5) {
                        ForEach(vm.rolePlan.roles) { role in
                            let assigned = vm.rolePlan.nodeIDs(for: role.id)
                            HStack(spacing: 4) {
                                HStack(spacing: 5) {
                                    Text(role.roleClass.glyph)
                                        .font(.system(size: 9))
                                        .foregroundStyle(p.textSecondary)
                                    Text(role.name)
                                        .font(.system(size: compact ? 10 : 10.5, weight: .medium))
                                        .foregroundStyle(p.textPrimary)
                                        .lineLimit(1)
                                }
                                .frame(width: compact ? 102 : 122, alignment: .leading)
                                .draggable(role.id)

                                ForEach(vm.nodes.prefix(4)) { node in
                                    let isAssignedHere = assigned.contains(node.id)
                                    Button {
                                        if isAssignedHere {
                                            vm.requestRoleAction(.unassign(roleID: role.id, fromNodeID: node.id))
                                        } else if let offlineHolder = assigned.first(where: { nid in vm.nodes.first(where: { $0.id == nid })?.isOnline == false }) {
                                            vm.requestRoleAction(.moveHeld(roleID: role.id, fromOfflineNodeID: offlineHolder, toOnlineNodeID: node.id))
                                        } else {
                                            vm.requestRoleAction(.assign(roleID: role.id, toNodeID: node.id))
                                        }
                                    } label: {
                                        ZStack {
                                            if isAssignedHere {
                                                if node.isOnline {
                                                    Circle()
                                                        .fill(p.green)
                                                        .frame(width: 8, height: 8)
                                                } else {
                                                    Circle()
                                                        .stroke(p.amber, lineWidth: 1.5)
                                                        .frame(width: 8, height: 8)
                                                }
                                            } else {
                                                Circle()
                                                    .fill(p.border.opacity(0.35))
                                                    .frame(width: 4, height: 4)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, minHeight: 16)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: .infinity)

                // Legend
                HStack(spacing: 12) {
                    HStack(spacing: 4) {
                        Circle().fill(p.green).frame(width: 6, height: 6)
                        Text("assigned")
                            .font(.system(size: 8.5, design: .monospaced))
                            .foregroundStyle(p.green)
                    }
                    HStack(spacing: 4) {
                        Circle().stroke(p.amber, lineWidth: 1.2).frame(width: 6, height: 6)
                        Text("held by unavailable Mac")
                            .font(.system(size: 8.5, design: .monospaced))
                            .foregroundStyle(p.amber)
                    }
                }
            }

            // Footer notice
            Text("Moves update the role plan only; nothing changes on a remote Mac. Every planned move asks [y/n] and can be undone.")
                .font(.system(size: 9))
                .foregroundStyle(p.textMuted)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(p.surface)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: 0.8))
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .padding(compact ? 8 : 11)
        .background(p.card)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Bottom Panel 2: Health & Alerts (+ Optional HiveDeck Tile)

struct HealthAndAlertsPanel: View {
    @Bindable var vm: OpsDeckViewModel
    let compact: Bool

    var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("HEALTH & ALERTS")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(p.green)
                Spacer()
                Text("v1 TOOLS")
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundStyle(p.green)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(p.green.opacity(0.12))
                    .overlay(Capsule().stroke(p.green.opacity(0.55), lineWidth: 0.8))
                    .clipShape(Capsule())
            }

            // Per-Mac status list
            VStack(spacing: 4) {
                ForEach(vm.nodes.prefix(4)) { node in
                    let h = HealthEvaluator.evaluateNode(node, rolePlan: vm.rolePlan)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(node.isOnline ? p.green : p.textMuted)
                            .frame(width: 6, height: 6)
                        Text(node.effectiveName)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(node.isOnline ? p.textPrimary : p.textMuted)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(h.level.rawValue)
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(node.isOnline ? p.green : p.textMuted)
                        if !compact {
                            Text(h.statusDetail)
                                .font(.system(size: 8.5, design: .monospaced))
                                .foregroundStyle(p.textMuted)
                                .frame(width: 58, alignment: .trailing)
                                .lineLimit(1)
                        }
                    }
                }
            }

            Text("ALERTS")
                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                .foregroundStyle(p.textMuted)
                .padding(.top, 2)

            if vm.alerts.isEmpty {
                Text("No active alerts")
                    .font(.system(size: 10))
                    .foregroundStyle(p.textMuted)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(vm.alerts.prefix(compact ? 2 : 3)) { alert in
                        HStack(spacing: 5) {
                            Circle()
                                .fill(alert.severity == .critical ? p.red : p.amber)
                                .frame(width: 5, height: 5)
                            Text(alert.title)
                                .font(.system(size: 9.5))
                                .foregroundStyle(p.textPrimary)
                                .lineLimit(1)
                        }
                    }
                }
            }

            Spacer(minLength: 0)

            // Optional HiveDeck Swarm Status Tile
            if vm.showHiveDeckTile && vm.hiveDeckStatus.isAvailable {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("HIVEDECK SWARM STATUS")
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .foregroundStyle(p.blue)
                            .lineLimit(1)
                        Spacer()
                        Text("OPTIONAL TILE")
                            .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(p.textMuted)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .overlay(Capsule().stroke(p.border, lineWidth: 0.8))
                    }
                    Text(vm.hiveDeckStatus.summary)
                        .font(.system(size: 9.5))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                    Button {
                        vm.openHiveDeck()
                    } label: {
                        Text("Open in HiveDeck →")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(p.blue)
                    }
                    .buttonStyle(.plain)
                }
                .padding(7)
                .background(p.surface)
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(p.blue.opacity(0.35), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 7))
            }
        }
        .padding(compact ? 8 : 11)
        .background(p.card)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Bottom Panel 3: MLX Assistant

struct AssistantPanel: View {
    @Bindable var vm: OpsDeckViewModel
    let compact: Bool

    var body: some View {
        let p = vm.palette
        let report = vm.advisory
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("MLX ASSISTANT")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(p.purple)
                Spacer()
                Text("v1 · ADVISORY")
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundStyle(p.purple)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(p.purple.opacity(0.14))
                    .overlay(Capsule().stroke(p.purple.opacity(0.55), lineWidth: 0.8))
                    .clipShape(Capsule())
            }

            if let firstHint = report?.hints.first {
                Text("ROLE-PLACEMENT HINT")
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(p.textMuted)
                Text("\(firstHint.headline). \(firstHint.rationale)")
                    .font(.system(size: compact ? 9.5 : 10.5))
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(compact ? 3 : 4)

                if let action = firstHint.suggestedAction {
                    Button {
                        vm.requestRoleAction(action)
                    } label: {
                        Text("Add to Plan…")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(p.purple.opacity(0.22))
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(p.purple.opacity(0.6), lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                }
            }

            if !compact, let summary = report?.healthSummary {
                Text("HEALTH SUMMARY")
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(p.textMuted)
                    .padding(.top, 2)
                Text(summary)
                    .font(.system(size: 10))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(5)
            }

            Spacer(minLength: 0)

            Text(report?.footerNote ?? "On-device MLX · suggests only, never acts")
                .font(.system(size: 8.5, design: .monospaced))
                .foregroundStyle(p.purple.opacity(0.85))
                .lineLimit(2)
        }
        .padding(compact ? 8 : 11)
        .background(p.card)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Bottom Panel 4: Changes & Events

struct ChangesEventsPanel: View {
    @Bindable var vm: OpsDeckViewModel
    let compact: Bool

    var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: 6) {
            Text("CHANGES & EVENTS")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(p.textSecondary)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(vm.events) { ev in
                        HStack(alignment: .top, spacing: 6) {
                            Circle()
                                .fill(toneColor(ev.tone, p: p))
                                .frame(width: 5, height: 5)
                                .padding(.top, 4)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(ev.relativeTime())
                                    .font(.system(size: 8.5, design: .monospaced))
                                    .foregroundStyle(p.textMuted)
                                Text(ev.message)
                                    .font(.system(size: compact ? 9.5 : 10))
                                    .foregroundStyle(p.textPrimary)
                                    .lineLimit(2)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(compact ? 8 : 11)
        .background(p.card)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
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
