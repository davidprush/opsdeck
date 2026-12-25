import SwiftUI
import OpsDeckCore

/// Shown beside the local node until a second Mac is linked.
struct PairingInvitationPanel: View {
    @Bindable var vm: OpsDeckViewModel
    let m: DeckMetrics

    var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: m.isTight ? 7 : m.s(11)) {
            HStack {
                DeckSectionLabel(text: "LINK ADDITIONAL MACS", color: p.blue, size: m.f(10.5), isTitle: true)
                Spacer()
                DeckPill(text: "6-DIGIT · SIGNED KEY CHECK", color: p.green, size: m.f(9, floor: 8))
            }
            Text("OpsDeck ships with no built-in fleet. Pair any Apple Silicon Mac over Thunderbolt, Ethernet or Wi-Fi.")
                .font(.system(size: m.f(13.5, floor: 11)))
                .foregroundStyle(p.textPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)

            HStack(spacing: m.s(12)) {
                VStack(alignment: .leading, spacing: 2) {
                    DeckSectionLabel(text: "THIS MAC'S 6-DIGIT CODE", color: p.textSecondary, size: m.f(9.5))
                    Text(vm.localPairingCode)
                        .font(.system(size: m.f(32), weight: .bold, design: p.mono))
                        .foregroundStyle(p.textPrimary)
                        .lineLimit(1)
                }
                .fixedSize()
                Spacer(minLength: 4)
                DeckButton(title: m.isTight ? "+ Add Mac" : "+ Add Mac (6-Digit Code)", foreground: .white, fill: p.blue, stroke: p.blue,
                           size: m.f(12.5), height: m.s(34), fillsWidth: false) {
                    vm.pairErrorMessage = nil
                    vm.showAddMacSheet = true
                }
            }
            .padding(.horizontal, m.s(14))
            .padding(.vertical, m.s(9))
            .deckInset(p, stroke: p.blue.opacity(0.4))

            PairingStepsRow(p: p, m: m)
                .frame(maxHeight: .infinity)

            LinkAvailabilityRow(vm: vm, m: m)

            Text("Key fingerprint \(vm.localIdentity.formattedFingerprint)")
                .font(.system(size: m.f(10.5, floor: 9.5), design: .monospaced))
                .foregroundStyle(p.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .deckPanel(p, padding: m.isTight ? 10 : m.s(14))
    }
}

struct PairingStepsRow: View {
    let p: OpsDeckPalette
    let m: DeckMetrics

    private let steps: [(String, String)] = [
        ("Install", "Open OpsDeck on the other Mac. No admin password is needed."),
        ("Enter the code", "Choose + Add Mac and type the 6-digit code that Mac shows."),
        ("Plan together", "Linked Macs share one fleet, one role plan and its health.")
    ]

    var body: some View {
        HStack(spacing: m.s(8)) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                VStack(alignment: .leading, spacing: m.s(5)) {
                    HStack(spacing: m.s(7)) {
                        Text("\(index + 1)")
                            .font(.system(size: m.f(11.5), weight: .bold, design: p.mono))
                            .foregroundStyle(p.blue)
                            .frame(width: m.s(22), height: m.s(22))
                            .background(p.blue.opacity(0.16))
                            .clipShape(Circle())
                        Text(step.0)
                            .font(.system(size: m.f(13, floor: 10.5), weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    Text(step.1)
                        .font(.system(size: m.f(12, floor: 10)))
                        .foregroundStyle(p.textSecondary)
                        .minimumScaleFactor(0.8)
                }
                .padding(m.s(9))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .deckInset(p)
            }
        }
    }
}

struct LinkAvailabilityRow: View {
    @Bindable var vm: OpsDeckViewModel
    let m: DeckMetrics

    var body: some View {
        let p = vm.palette
        let active = vm.activeLinkTypes
        HStack(spacing: m.s(8)) {
            cell("THUNDERBOLT", p.blue, active.contains(.thunderbolt), p)
            cell("ETHERNET", p.amber, active.contains(.ethernet), p)
            cell("WI-FI", p.purple, active.contains(.wifi), p)
        }
    }

    private func cell(_ name: String, _ color: Color, _ isActive: Bool, _ p: OpsDeckPalette) -> some View {
        HStack(spacing: 5) {
            Circle().fill(isActive ? color : p.textMuted).frame(width: 6, height: 6)
            Text(p.chrome(name))
                .font(.system(size: m.f(10), weight: .bold, design: p.mono))
                .foregroundStyle(isActive ? color : p.textSecondary)
            Spacer(minLength: 2)
            Text(isActive ? "active" : "not active")
                .font(.system(size: m.f(10.5)))
                .foregroundStyle(p.textSecondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, m.s(9))
        .frame(maxWidth: .infinity)
        .frame(height: m.s(26))
        .deckInset(p)
    }
}
