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
        GeometryReader { geo in
            let m = DeckMetrics(contentSize: geo.size)
            let gap: CGFloat = compact ? 8 : 10
            let solo = vm.nodes.count == 1
            let availableHeight = max(0, geo.size.height - gap)
            let topHeight = (availableHeight * (solo ? 0.57 : (m.isTight ? 0.53 : 0.51))).rounded()
            let bottomHeight = availableHeight - topHeight

            VStack(spacing: gap) {
                Group {
                    if solo, let local = vm.nodes.first {
                        HStack(spacing: gap) {
                            MacFleetCardView(vm: vm, node: local, m: m, height: topHeight)
                                .frame(width: ((geo.size.width - gap) * 0.45).rounded())
                            PairingInvitationPanel(vm: vm, m: m)
                        }
                    } else {
                        HStack(spacing: gap) {
                            ForEach(vm.nodes.prefix(4)) { node in
                                MacFleetCardView(vm: vm, node: node, m: m, height: topHeight)
                            }
                        }
                    }
                }
                .frame(width: geo.size.width, height: topHeight)

                bottomPanels(width: geo.size.width, height: bottomHeight, gap: gap, m: m)
                    .frame(width: geo.size.width, height: bottomHeight)
            }
        }
    }

    /// The four prototype panels stay side by side at every size; only their shares change.
    private func bottomPanels(width: CGFloat, height: CGFloat, gap: CGFloat, m: DeckMetrics) -> some View {
        let usable = width - gap * 3
        let shares: [CGFloat] = m.isTight ? [0.30, 0.23, 0.235, 0.235] : [0.355, 0.23, 0.22, 0.195]
        let pad = m.isTight ? 8 : m.s(12)
        return HStack(spacing: gap) {
            RoleAssignmentBoardPanel(vm: vm, m: m, padding: pad)
                .frame(width: (usable * shares[0]).rounded())
            HealthAndAlertsPanel(vm: vm, m: m, padding: pad)
                .frame(width: (usable * shares[1]).rounded())
            AssistantPanel(vm: vm, m: m, padding: pad)
                .frame(width: (usable * shares[2]).rounded())
            ChangesEventsPanel(vm: vm, m: m, padding: pad)
        }
    }
}
