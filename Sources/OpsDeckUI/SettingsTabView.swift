import SwiftUI
import OpsDeckCore

public struct SettingsTabView: View {
    @Bindable public var vm: OpsDeckViewModel

    public init(vm: OpsDeckViewModel) {
        self.vm = vm
    }

    public var body: some View {
        GeometryReader { geo in
            let m = DeckMetrics(contentSize: geo.size)
            let gap: CGFloat = m.isTight ? 8 : 10
            HStack(spacing: gap) {
                pairingPanel(m: m)
                VStack(spacing: gap) {
                    appearancePanel(m: m).fixedSize(horizontal: false, vertical: true)
                    linkedSystemsPanel(m: m)
                    fleetDataPanel(m: m).fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: (geo.size.width * 0.38).rounded())
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    // MARK: Pairing

    private func pairingPanel(m: DeckMetrics) -> some View {
        let p = vm.palette
        return VStack(alignment: .leading, spacing: m.isTight ? 8 : m.s(11)) {
            DeckSectionLabel(text: "PAIRING · 6-DIGIT CODE, SIGNED KEY CHECK", color: p.blue, size: m.f(11), isTitle: true)
            HStack(spacing: m.s(14)) {
                VStack(alignment: .leading, spacing: 2) {
                    DeckSectionLabel(text: "THIS MAC'S PAIRING CODE", color: p.textSecondary, size: m.f(10))
                    MaskedCodeView(code: vm.localPairingCode, style: .plain,
                                   fontSize: m.f(34), fontDesign: p.mono,
                                   textColor: p.textPrimary, buttonColor: p.blue)
                }
                .fixedSize()
                Spacer(minLength: 4)
                DeckButton(title: "Regenerate Code", foreground: p.textPrimary, fill: p.card, stroke: p.borderStrong,
                           size: m.f(12), height: m.s(32), fillsWidth: false) { vm.regeneratePairingCode() }
            }
            .padding(.horizontal, m.s(14))
            .padding(.vertical, m.s(10))
            .deckInset(p, stroke: p.blue.opacity(0.4))

            PairingStepsRow(p: p, m: m)
                .frame(maxHeight: m.s(150))
            LinkAvailabilityRow(vm: vm, m: m)

            VStack(alignment: .leading, spacing: m.s(4)) {
                DeckSectionLabel(text: "IDENTITY KEY FINGERPRINT (SHA-256)", color: p.textSecondary, size: m.f(10))
                Text(vm.localIdentity.formattedFingerprint)
                    .font(.system(size: m.f(14), design: .monospaced))
                    .foregroundStyle(p.cyan)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("Port \(String(vm.listeningPort)) · Bonjour \(OpsDeckConstants.bonjourServiceType) · Fleet epoch \(String(vm.fleetEpoch))")
                    .font(.system(size: m.f(11, floor: 10), design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            HStack {
                DeckSectionLabel(text: "DISCOVERED NEARBY MACS (\(vm.discoveredPeers.count))", color: p.textSecondary, size: m.f(10))
                Spacer(minLength: 4)
                DeckButton(title: "Headless Setup…", foreground: p.textPrimary, fill: p.card, stroke: p.borderStrong,
                           size: m.f(11.5), height: m.s(29), fillsWidth: false) {
                    vm.showHeadlessSetupSheet = true
                }
                DeckButton(title: "+ Add Mac (6-Digit Code)", foreground: .white, fill: p.blue, stroke: p.blue,
                           size: m.f(12), height: m.s(29), fillsWidth: false) {
                    vm.pairErrorMessage = nil
                    vm.pairErrorIsTimeout = false
                    vm.showAddMacSheet = true
                }
            }
            discoveredArea(m: m, p: p)
        }
        .deckPanel(p, padding: m.isTight ? 10 : m.s(14))
    }

    private static let discoveryTips = [
        "Connect both Macs to the same network, or join them with a Thunderbolt or Ethernet cable.",
        "Allow OpsDeck under System Settings, Privacy & Security, Local Network.",
        "Enter the other Mac's hostname or IP address in + Add Mac."
    ]

    @ViewBuilder
    private func discoveredArea(m: DeckMetrics, p: OpsDeckPalette) -> some View {
        if vm.discoveredPeers.isEmpty {
            HStack(alignment: .top, spacing: m.s(14)) {
                VStack(alignment: .leading, spacing: m.s(5)) {
                    Text("Listening for nearby Macs")
                        .font(.system(size: m.f(14, floor: 11.5), weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                    Text("Macs with OpsDeck open appear here on their own.")
                        .font(.system(size: m.f(12, floor: 10)))
                        .foregroundStyle(p.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: m.s(170), alignment: .leading)
                .frame(maxHeight: .infinity)
                VStack(alignment: .leading, spacing: 0) {
                    DeckSectionLabel(text: "MAC NOT LISTED?", color: p.textSecondary, size: m.f(10))
                    ForEach(Self.discoveryTips, id: \.self) { tip in
                        Text(tip)
                            .font(.system(size: m.f(12.5, floor: 10)))
                            .foregroundStyle(p.textDetail)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            .overlay(alignment: .top) { p.border.frame(height: 1) }
                    }
                }
            }
            .padding(m.s(12))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .deckInset(p)
        } else {
            ScrollView(.vertical) {
                VStack(spacing: m.s(6)) {
                    ForEach(vm.discoveredPeers) { peer in
                        HStack(spacing: 8) {
                            Text(peer.displayName)
                                .font(.system(size: m.f(13, floor: 11), weight: .semibold))
                                .foregroundStyle(p.textPrimary)
                                .lineLimit(1)
                            DeckPill(text: peer.linkType.badgeLabel, color: p.blue, size: m.f(9))
                            Spacer(minLength: 4)
                            DeckButton(title: "Pair…", foreground: .white, fill: p.blue, stroke: p.blue, size: m.f(12), height: m.s(28), fillsWidth: false) {
                                vm.pairHostInput = peer.host
                                vm.pairPortInput = "\(peer.port)"
                                vm.showAddMacSheet = true
                            }
                        }
                        .padding(m.s(9))
                        .deckInset(p)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    // MARK: Appearance

    private func appearancePanel(m: DeckMetrics) -> some View {
        let p = vm.palette
        return VStack(alignment: .leading, spacing: m.s(9)) {
            DeckSectionLabel(text: "APPEARANCE & INTEGRATIONS", color: p.blue, size: m.f(11), isTitle: true)
            DeckSectionLabel(text: "THEME", color: p.textSecondary, size: m.f(10))
            Text("System follows macOS: OpsDeck Dark when macOS is dark, OpsDeck Light when macOS is light. System never resolves to HUDdy or HUDdy Slate.")
                .font(.system(size: m.f(11.5, floor: 10)))
                .foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: m.s(6)) {
                ForEach(OpsDeckThemeMode.allCases) { mode in themeTile(mode, m: m, p: p) }
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show HiveDeck swarm-status tile")
                        .font(.system(size: m.f(13, floor: 11)))
                        .foregroundStyle(p.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(vm.hiveDeckStatus.isAvailable
                         ? "Detected: \(vm.hiveDeckStatus.summary)"
                         : "HiveDeck not detected on this Mac (tile stays hidden)")
                        .font(.system(size: m.f(11.5, floor: 10)))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 4)
                Toggle("Show HiveDeck swarm-status tile", isOn: Binding(get: { vm.showHiveDeckTile }, set: { vm.setShowHiveDeckTile($0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Allow remote process control (opt-in)")
                        .font(.system(size: m.f(12.5, floor: 10.5)))
                        .foregroundStyle(p.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(vm.allowRemoteProcessControl
                         ? "Linked Macs may request Terminate/Kill with confirmation"
                         : "Read-only for remote Macs (default)")
                        .font(.system(size: m.f(11, floor: 9.5)))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 4)
                Toggle("Allow remote process control", isOn: Binding(get: { vm.allowRemoteProcessControl }, set: { vm.setAllowRemoteProcessControl($0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
        }
        .settingsCard(p, m: m)
    }

    private func themeTile(_ mode: OpsDeckThemeMode, m: DeckMetrics, p: OpsDeckPalette) -> some View {
        let selected = vm.themeMode == mode
        let note: String = switch mode {
        case .system: "Follows macOS"
        case .dark: "macOS dark appearance"
        case .light: "macOS light appearance"
        case .huddy: "Navy HUD"
        case .slate: "Slate grey HUD"
        }
        return Button { vm.setTheme(mode) } label: {
            VStack(alignment: .leading, spacing: m.s(3)) {
                HStack(spacing: 0) {
                    if mode == .system {
                        themeSwatch(.dark)
                        themeSwatch(.light)
                    } else {
                        themeSwatch(mode)
                    }
                }
                .frame(height: m.s(34))
                .clipShape(RoundedRectangle(cornerRadius: 5))
                Text(mode == .system ? "System (default)" : mode.title)
                    .font(.system(size: m.f(11.5, floor: 9.5), weight: .semibold))
                    .foregroundStyle(selected ? p.blue : p.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if !m.isTight {
                    Text(note)
                        .font(.system(size: m.f(10, floor: 9)))
                        .foregroundStyle(p.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(m.isTight ? 4 : m.s(6))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(selected ? p.blue.opacity(0.16) : p.surface)
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(selected ? p.blue : p.border, lineWidth: selected ? 1.5 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.title)
        .accessibilityHint(note)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func themeSwatch(_ mode: OpsDeckThemeMode) -> some View {
        let look = OpsDeckPalette.forMode(mode)
        return VStack(alignment: .leading, spacing: 3) {
            Capsule().fill(look.blue).frame(width: 14, height: 3)
            RoundedRectangle(cornerRadius: 2).fill(look.borderStrong)
        }
        .padding(5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(look.bg)
    }

    // MARK: Linked systems

    private func linkedSystemsPanel(m: DeckMetrics) -> some View {
        let p = vm.palette
        return VStack(alignment: .leading, spacing: m.s(9)) {
            HStack {
                DeckSectionLabel(text: "SYSTEMS IN THIS FLEET (\(vm.nodes.count))", color: p.blue, size: m.f(11), isTitle: true)
                Spacer(minLength: 4)
                Text("\(vm.onlineCount) online")
                    .font(.system(size: m.f(11, floor: 10), design: p.mono))
                    .foregroundStyle(p.textSecondary)
            }
            GeometryReader { geo in
                let gap = m.s(6)
                let rowHeight = DeckMetrics.rowHeight(available: geo.size.height, count: vm.nodes.count, spacing: gap, min: m.s(44), max: m.s(130))
                ScrollView(.vertical) {
                    VStack(spacing: gap) {
                        ForEach(vm.nodes) { node in systemRow(node, m: m, p: p).frame(height: rowHeight) }
                        if vm.nodes.count == 1 {
                            Text("Macs you pair are listed here, and stay listed while they are unavailable.")
                                .font(.system(size: m.f(12, floor: 10)))
                                .foregroundStyle(p.textSecondary)
                                .minimumScaleFactor(0.8)
                                .padding(.horizontal, m.s(10))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: max(0, geo.size.height - rowHeight - gap))
                                .deckInset(p)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .deckPanel(p, padding: m.isTight ? 10 : m.s(13))
    }

    private func systemRow(_ node: FleetNode, m: DeckMetrics, p: OpsDeckPalette) -> some View {
        HStack(spacing: m.s(9)) {
            Circle().fill(node.isOnline ? p.green : p.textMuted).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(node.effectiveName)
                    .font(.system(size: m.f(13.5, floor: 11), weight: .semibold))
                    .foregroundStyle(node.isOnline ? p.textPrimary : p.textSecondary)
                Text(node.isOnline ? "\(p.chrome(node.linkType.badgeLabel)) · \(node.telemetry.uptimeFormatted)" : "Last seen \(node.lastSeenLabel())")
                    .font(.system(size: m.f(11, floor: 10), design: p.mono))
                    .foregroundStyle(p.textSecondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            Spacer(minLength: 4)
            if node.isLocal {
                DeckPill(text: "THIS MAC", color: p.blue, size: m.f(9, floor: 8))
            } else {
                DeckButton(title: "Remove…", foreground: p.red, fill: p.red.opacity(0.1), stroke: p.red.opacity(0.45),
                           size: m.f(11.5, floor: 10), height: m.s(27), fillsWidth: false) { vm.pendingRemoveNode = node }
            }
        }
        .padding(.horizontal, m.s(11))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .deckInset(p)
    }

    // MARK: Fleet data

    private func fleetDataPanel(m: DeckMetrics) -> some View {
        let p = vm.palette
        return VStack(alignment: .leading, spacing: m.s(8)) {
            DeckSectionLabel(text: "FLEET DATA", color: p.red, size: m.f(11), isTitle: true)
            Text("Reset Local Fleet clears all linked remote Macs, defined roles and the role plan on this Mac. This Mac's own local node and identity remain intact.")
                .font(.system(size: m.f(12, floor: 10.5)))
                .foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            DeckButton(title: "Reset Local Fleet…", foreground: p.red, fill: p.red.opacity(0.12), stroke: p.red.opacity(0.55),
                       size: m.f(12), height: m.s(30), fillsWidth: false) { vm.pendingResetConfirmation = true }
        }
        .settingsCard(p, m: m)
    }
}

private extension View {
    func settingsCard(_ p: OpsDeckPalette, m: DeckMetrics) -> some View {
        self
            .padding(m.isTight ? 10 : m.s(13))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(p.card)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
