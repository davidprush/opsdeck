import SwiftUI
import OpsDeckCore
import OpsDeckRoles
import OpsDeckHealth

struct MacFleetCardView: View {
    @Bindable var vm: OpsDeckViewModel
    let node: FleetNode
    let m: DeckMetrics
    let height: CGFloat

    private static let maxVisibleRoles = 6

    var body: some View {
        let p = vm.palette
        let online = node.isOnline
        let checking = node.isChecking
        let roles = vm.rolePlan.roles(on: node.id)
        let held = checking ? [] : vm.rolePlan.heldOnlyOffline(on: node.id, in: vm.nodes)
        let stroke = node.isLocal ? p.blue.opacity(0.9) : ((online || checking) ? p.border : p.border.opacity(0.7))

        VStack(alignment: .leading, spacing: m.isTight ? 5 : m.s(8)) {
            header(p: p, online: online)
            linkBox(p: p, online: online)
            meters(p: p, online: online)
            DeckSectionLabel(
                text: rolesTitle(online: online, count: roles.count, held: held.count),
                color: held.isEmpty ? p.textSecondary : p.amber,
                size: m.f(10)
            )
            rolesRegion(p: p, online: online, roles: roles, held: held)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            actions(p: p, online: online, hasHeldRoles: !held.isEmpty)
        }
        .deckPanel(
            p,
            padding: m.isTight ? 9 : m.s(13),
            fill: (online || checking) ? p.card : p.cardDim,
            stroke: stroke,
            lineWidth: node.isLocal ? 1.5 : 1
        )
        .contentShape(Rectangle())
        .onTapGesture {
            vm.openInspector(for: node.id)
        }
    }

    private func rolesTitle(online: Bool, count: Int, held: Int) -> String {
        if node.isChecking {
            return count == 0 ? "FLEET ROLES · CHECKING…" : "FLEET ROLES · \(count) ASSIGNED · CHECKING…"
        }
        if !online {
            if held > 0 { return "FLEET ROLES · HELD · REASSIGNABLE" }
            return count == 0 ? "FLEET ROLES · NONE HELD" : "FLEET ROLES · ALSO ON AN ONLINE MAC"
        }
        let hidden = count - Self.maxVisibleRoles
        return "FLEET ROLES · \(count) ASSIGNED" + (hidden > 0 ? " · +\(hidden) IN ROLES TAB" : "")
    }

    // MARK: Header

    private func header(p: OpsDeckPalette, online: Bool) -> some View {
        let tile = m.s(36)
        let level = HealthEvaluator.evaluateNode(node, rolePlan: vm.rolePlan).level
        return HStack(spacing: m.s(9)) {
            Text(node.monogram)
                .font(.system(size: m.f(13), weight: .bold, design: p.mono))
                .foregroundStyle(online ? p.blue : p.textMuted)
                .frame(width: tile, height: tile)
                .background(online ? p.blue.opacity(0.14) : p.surface)
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(online ? p.blue.opacity(0.45) : p.border, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 7))

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(node.effectiveName)
                        .font(.system(size: m.f(17), weight: .bold))
                        .foregroundStyle(online ? p.textPrimary : p.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if node.isLocal {
                        DeckPill(text: "THIS MAC", color: p.blue, size: m.f(8.5, floor: 7.5))
                    }
                    if let label = node.cardKindLabel {
                        let unknown = label == "KIND UNKNOWN"
                        DeckPill(text: label, color: unknown ? p.amber : p.purple, size: m.f(8.5, floor: 7.5))
                            .help(unknown
                                  ? "This Mac has not confirmed with a signature whether it runs headless or windowed."
                                  : "This Mac runs OpsDeck headless, via opsdeckctl serve.")
                            .accessibilityLabel(unknown ? "Node kind unknown" : "Headless node")
                    }
                }
                Text(node.coreSummary.isEmpty ? node.chipName : node.coreSummary)
                    .font(.system(size: m.f(11.5, floor: 10), design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 2)
            DeckPill(text: level.rawValue, color: p.healthColor(level), size: m.f(9.5, floor: 8))
        }
    }

    // MARK: Link details

    private func linkBox(p: OpsDeckPalette, online: Bool) -> some View {
        let color = online ? p.textDetail : p.textSecondary
        let size = m.f(11.5, floor: 10.5)
        let pill = DeckPill(
            text: online ? node.linkType.viaLabel : node.offlineLinkLabel,
            color: online ? p.blue : p.textSecondary,
            size: m.f(9.5, floor: 8.5)
        )
        let uptime = Text(online ? node.telemetry.uptimeFormatted : (node.isChecking ? "Checking…" : "last seen \(node.lastSeenLabel())"))
            .font(.system(size: size, weight: .medium, design: p.mono))
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        let detail = LinkDetailText(
            text: node.linkDetail,
            color: color,
            size: size,
            expandable: !online && !node.isChecking && !node.isLocal,
            p: p
        )

        return VStack(alignment: .leading, spacing: m.s(4)) {
            if m.isTight {
                HStack(spacing: 6) {
                    pill
                    Spacer(minLength: 2)
                    uptime
                }
                if !node.linkDetail.isEmpty { detail }
            } else {
                HStack(spacing: 7) {
                    pill
                    if !node.linkDetail.isEmpty { detail }
                    Spacer(minLength: 4)
                    uptime.fixedSize()
                }
            }
            if !node.hardwareSummary.isEmpty {
                Text(node.hardwareSummary)
                    .font(.system(size: size, weight: .medium))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(.horizontal, m.s(9))
        .padding(.vertical, m.isTight ? 4 : m.s(6))
        .frame(maxWidth: .infinity, alignment: .leading)
        .deckInset(p)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Meters

    private func meters(p: OpsDeckPalette, online: Bool) -> some View {
        let t = node.telemetry
        return VStack(spacing: 0) {
            meter("CPU", t.cpuPercent / 100, "\(Int(t.cpuPercent.rounded()))%", p.blue, p, online)
            meter("RAM", t.ramUsageRatio, "\(Int(t.ramUsedGB.rounded())) / \(Int(t.ramTotalGB.rounded())) GB", p.blue, p, online)
            meter("SWAP", t.swapUsageRatio, t.swapUsedGB < 0.05 ? "0 MB" : String(format: "%.1f GB", t.swapUsedGB), t.swapUsedGB >= 0.15 ? p.amber : p.blue, p, online)
            meter("GPU", t.gpuPercent / 100, "\(Int(t.gpuPercent.rounded()))%", p.purple, p, online)
        }
    }

    private func meter(_ label: String, _ ratio: Double, _ value: String, _ color: Color, _ p: OpsDeckPalette, _ online: Bool) -> some View {
        HStack(spacing: m.s(8)) {
            Text(p.chrome(label))
                .font(.system(size: m.f(10.5, floor: 9), weight: .semibold, design: p.mono))
                .foregroundStyle(p.textSecondary)
                .frame(width: m.s(34), alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(p.track)
                    if online && ratio > 0 {
                        Capsule().fill(color)
                            .frame(width: max(3, geo.size.width * min(1, max(0, ratio))))
                    }
                }
            }
            .frame(height: m.s(6))
            Text(online ? value : "—")
                .font(.system(size: m.f(11, floor: 9.5), weight: .medium, design: p.mono))
                .foregroundStyle(online ? p.textPrimary : p.textMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: m.s(88), alignment: .trailing)
        }
        .frame(height: min(m.s(26), max(13, height * 0.053)))
    }

    // MARK: Roles

    @ViewBuilder
    private func rolesRegion(p: OpsDeckPalette, online: Bool, roles: [FleetRole], held: [FleetRole]) -> some View {
        if roles.isEmpty {
            VStack(spacing: m.s(8)) {
                Text(online ? "No roles assigned yet" : "No roles held by this Mac")
                    .font(.system(size: m.f(13), weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                Text(online
                     ? "Define your own fleet roles, then plan them onto this Mac."
                     : "The app keeps running while this Mac is unavailable.")
                    .font(.system(size: m.f(11.5, floor: 10)))
                    .foregroundStyle(p.textSecondary)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
                if online {
                    DeckButton(title: "Define Fleet Roles", foreground: p.blue, fill: p.blue.opacity(0.12), stroke: p.blue.opacity(0.5),
                               size: m.f(11.5), height: m.s(27), fillsWidth: false) { vm.activeTab = .roles }
                }
            }
            .padding(m.s(6))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .deckInset(p)
        } else {
            let visible = Array(roles.prefix(Self.maxVisibleRoles))
            let gap = m.s(5)
            VStack(spacing: gap) {
                ForEach(Array(stride(from: 0, to: visible.count, by: 2)), id: \.self) { start in
                    HStack(spacing: gap) {
                        roleChip(visible[start], p: p, online: online, isHeld: held.contains(visible[start]))
                        if start + 1 < visible.count {
                            roleChip(visible[start + 1], p: p, online: online, isHeld: held.contains(visible[start + 1]))
                        } else {
                            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .frame(maxHeight: m.s(online ? 58 : 36))
                }
                if !online {
                    let tone = held.isEmpty ? p.textSecondary : p.amber
                    Text("Greyed, not blocking: the app keeps running, and its " + (held.isEmpty
                        ? "\(roles.count) \(roles.count == 1 ? "role is" : "roles are") also on an online Mac."
                        : "\(held.count) held \(held.count == 1 ? "role" : "roles") can move or merge elsewhere."))
                        .font(.system(size: m.f(12, floor: 10), weight: .medium))
                        .foregroundStyle(tone)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, m.s(10))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .background(tone.opacity(0.07))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(tone.opacity(0.3), lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
            }
        }
    }

    private func roleChip(_ role: FleetRole, p: OpsDeckPalette, online: Bool, isHeld: Bool) -> some View {
        HStack(spacing: m.s(5)) {
            Text(online ? role.roleClass.glyph : "▲")
                .font(.system(size: m.f(10)))
                .foregroundStyle(online ? p.green : p.textMuted)
            Text(role.name)
                .font(.system(size: m.f(12, floor: 9.5), weight: .medium))
                .foregroundStyle(online ? p.textPrimary : p.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Spacer(minLength: 2)
            if !online || role.isPinnedClass {
                Text(p.chrome(online ? "PINNED" : isHeld ? "held" : "shared"))
                    .font(.system(size: m.f(8.5, floor: 7), weight: .bold, design: p.mono))
                    .foregroundStyle(online ? p.amber : p.textSecondary)
                    .fixedSize()
            }
        }
        .padding(.horizontal, m.s(8))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .deckInset(p)
    }

    // MARK: Actions

    private func actions(p: OpsDeckPalette, online: Bool, hasHeldRoles: Bool) -> some View {
        let size = m.f(11.5, floor: 10)
        let buttonHeight = m.isTight ? 24 : m.s(29)
        return HStack(spacing: m.s(6)) {
            DeckButton(
                title: "Inspect",
                foreground: online ? .white : p.textPrimary,
                fill: online ? p.blue : p.surface,
                stroke: online ? p.blue : p.borderStrong,
                size: size,
                height: buttonHeight,
                fillsWidth: true
            ) {
                vm.openInspector(for: node.id)
            }

            if !online && hasHeldRoles {
                DeckButton(
                    title: "Move Held…",
                    foreground: p.amber,
                    fill: p.amber.opacity(0.14),
                    stroke: p.amber.opacity(0.6),
                    size: size,
                    height: buttonHeight,
                    fillsWidth: false
                ) {
                    vm.planningMoveNode = node
                }
            }

            Menu {
                Button(online ? "Plan Role Move…" : (hasHeldRoles ? "Plan Held-Role Move…" : "View Roles")) {
                    if online || hasHeldRoles {
                        vm.planningMoveNode = node
                    } else {
                        vm.activeTab = .roles
                    }
                }
                Button("Rename Label…") {
                    vm.renamingNode = node
                }
                Button("Edit Addresses…") {
                    vm.editingAddressesNode = node
                }
                .disabled(node.isLocal)
                Divider()
                Button("Remove from Fleet…", role: .destructive) {
                    if !node.isLocal { vm.pendingRemoveNode = node }
                }
                .disabled(node.isLocal)
            } label: {
                Text("•••")
                    .font(.system(size: size, weight: .bold))
                    .foregroundStyle(p.textPrimary)
                    .frame(width: m.isTight ? 30 : 34, height: buttonHeight)
                    .background(p.surface)
                    .overlay(RoundedRectangle(cornerRadius: p.isMac ? 6 : 5).stroke(p.borderStrong, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: p.isMac ? 6 : 5))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More actions for \(node.effectiveName)")
        }
    }
}

/// Keeps the card's detail on one line and shows the full text of an unreachable reason on hover or click.
private struct LinkDetailText: View {
    let text: String
    let color: Color
    let size: CGFloat
    let expandable: Bool
    let p: OpsDeckPalette
    @State private var showFull = false

    var body: some View {
        let label = Text(text)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.8)

        if expandable {
            Button {
                showFull.toggle()
            } label: {
                label
            }
            .buttonStyle(.plain)
            .help(text)
            .accessibilityHint("Shows the full reason and every address tried")
            .popover(isPresented: $showFull) {
                UnreachableReasonPopoverContent(text: text, size: size, p: p)
            }
        } else {
            label.help(text)
        }
    }
}

/// The click popover that shows the full unreachable reason. Internal so an offscreen render can draw the same view.
struct UnreachableReasonPopoverContent: View {
    let text: String
    let size: CGFloat
    let p: OpsDeckPalette

    var body: some View {
        ScrollView(.vertical) {
            Text(text)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(p.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(14)
        }
        .frame(width: 320)
        .frame(maxHeight: 240)
        .background(p.card)
    }
}
