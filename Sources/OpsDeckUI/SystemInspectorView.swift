import SwiftUI
import OpsDeckCore

public struct SystemInspectorView: View {
    @Bindable public var vm: OpsDeckViewModel
    public let node: FleetNode

    @State private var processSearch: String = ""
    @State private var processSort: ProcessSortField = .cpu
    @State private var treeMode: Bool = false
    @State private var pendingAction: PendingProcessAction? = nil

    enum ProcessSortField: String, CaseIterable, Identifiable {
        case cpu = "CPU%"
        case memory = "Mem"
        case pid = "PID"
        case name = "Name"
        var id: String { rawValue }
    }

    struct PendingProcessAction: Identifiable {
        let id = UUID()
        let process: ProcessEntry
        let signal: ProcessSignal
    }

    public init(vm: OpsDeckViewModel, node: FleetNode) {
        self.vm = vm
        self.node = node
    }

    public var body: some View {
        let p = vm.palette
        GeometryReader { geo in
            let compact = geo.size.width < 1100
            VStack(spacing: 10) {
                topBar(p: p, compact: compact)

                if let snap = vm.inspectorSnapshot, snap.nodeID == node.id {
                    inspectorGrid(p: p, snap: snap, size: geo.size)
                } else {
                    fallbackPanel(p: p)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .confirmationDialog(
            pendingAction.map { "\($0.signal.label) \($0.process.program) (PID \($0.process.pid))?" } ?? "",
            isPresented: Binding(
                get: { pendingAction != nil },
                set: { if !$0 { pendingAction = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let act = pendingAction {
                Button(act.signal == .kill ? "Force Kill (SIGKILL)" : "Terminate (SIGTERM)", role: .destructive) {
                    let chosen = act
                    pendingAction = nil
                    Task { await vm.performProcessAction(pid: chosen.process.pid, signal: chosen.signal, on: node.id) }
                }
                Button("Cancel", role: .cancel) { pendingAction = nil }
            }
        } message: {
            if let act = pendingAction {
                Text("This sends \(act.signal.label) to \(act.process.program) on \(node.effectiveName).")
            }
        }
    }

    // MARK: - Top Breadcrumb & Controls Bar

    private func topBar(p: OpsDeckPalette, compact: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                vm.closeInspector()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Fleet")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(p.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(p.surface)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.borderStrong, lineWidth: 1))
            }
            .buttonStyle(.plain)

            HStack(spacing: 6) {
                Text("/")
                    .foregroundStyle(p.textMuted)
                Text(node.effectiveName)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(1)
                if node.isLocal {
                    DeckPill(text: p.chrome("THIS MAC"), color: p.blue, size: 9.5)
                }
                if node.runsHeadless == true {
                    DeckPill(text: p.chrome("HEADLESS"), color: p.purple, size: 9.5)
                }
                DeckPill(
                    text: p.chrome(node.isOnline ? "HEALTHY" : "DEGRADED"),
                    color: node.isOnline ? p.green : p.red,
                    size: 9.5
                )
                DeckPill(
                    text: p.chrome(node.isLocal ? node.linkType.badgeLabel : node.linkType.viaLabel),
                    color: p.blue,
                    size: 9.5
                )
            }

            Spacer(minLength: 6)

            // Quick-switch linked Mac pills
            if !compact && vm.nodes.count > 1 {
                HStack(spacing: 4) {
                    ForEach(vm.nodes) { peer in
                        let selected = peer.id == node.id
                        Button {
                            vm.openInspector(for: peer.id)
                        } label: {
                            Text(peer.effectiveName)
                                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? .white : (peer.isOnline ? p.textPrimary : p.textMuted))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(selected ? p.blue : p.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(selected ? p.blue : p.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Refresh selector: 500ms / 1s / 2s / 5s
            HStack(spacing: 2) {
                ForEach(InspectorRefreshInterval.allCases) { interval in
                    let active = vm.inspectorRefreshInterval == interval
                    Button {
                        vm.setInspectorRefresh(interval)
                    } label: {
                        Text(interval.rawValue)
                            .font(.system(size: 10.5, weight: active ? .bold : .medium, design: p.mono))
                            .foregroundStyle(active ? .white : p.textSecondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(active ? p.blue : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(p.surface)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: 1))

            Button {
                vm.toggleInspectorPause()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: vm.inspectorPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 10))
                    Text(vm.inspectorPaused ? "Resume" : "Pause")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(vm.inspectorPaused ? p.amber : p.textPrimary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(vm.inspectorPaused ? p.amber.opacity(0.14) : p.surface)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(vm.inspectorPaused ? p.amber.opacity(0.5) : p.borderStrong, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .deckPanel(p, padding: 0)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Main Grid

    private func inspectorGrid(p: OpsDeckPalette, snap: NodeDetailTelemetrySnapshot, size: CGSize) -> some View {
        let topHeight = max(210, min(275, (size.height - 64) * 0.44))
        let leftWidth = max(340, min(460, size.width * 0.36))

        return VStack(spacing: 10) {
            // Top Row: CPU + GPU + Memory & Swap
            HStack(spacing: 10) {
                cpuCard(p: p, cpu: snap.cpu)
                    .frame(maxWidth: .infinity)
                gpuCard(p: p, gpu: snap.gpu)
                    .frame(width: max(250, size.width * 0.27))
                memoryCard(p: p, mem: snap.memory)
                    .frame(width: max(280, size.width * 0.30))
            }
            .frame(height: topHeight)

            // Bottom Row: (Disks + Network) | Processes
            HStack(spacing: 10) {
                VStack(spacing: 10) {
                    disksCard(p: p, snap: snap)
                    networkCard(p: p, snap: snap)
                }
                .frame(width: leftWidth)

                processesCard(p: p, snap: snap)
                    .frame(maxWidth: .infinity)
            }
            .frame(maxHeight: .infinity)
        }
    }

    // MARK: - CPU Card

    private func cpuCard(p: OpsDeckPalette, cpu: CPUDetailSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                DeckSectionLabel(text: "CPU", color: p.blue, size: 10.5, isTitle: true)
                Text(String(format: "%.1f%%", cpu.totalPercent))
                    .font(.system(size: 17, weight: .bold, design: p.mono))
                    .foregroundStyle(p.textPrimary)
                Text(cpu.chipName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                DeckPill(
                    text: cpu.thermal.label,
                    color: cpu.thermal == .nominal ? p.green : (cpu.thermal == .fair ? p.amber : p.red),
                    size: 9
                )
                if cpu.hasBattery, let pct = cpu.batteryPercent {
                    DeckPill(
                        text: "\(Int(pct.rounded()))%\(cpu.batteryCharging == true ? " ⚡" : "")",
                        color: pct > 25 ? p.green : p.amber,
                        size: 9
                    )
                }
            }

            // Metal-backed rolling history graph
            HistorySparklineCanvas(
                values: vm.inspectorCPUHistory.isEmpty ? [cpu.totalPercent] : vm.inspectorCPUHistory,
                secondaryValues: nil,
                primaryColor: p.blue,
                secondaryColor: p.cyan,
                gridColor: p.border,
                maxValue: 100
            )
            .frame(height: 62)
            .deckInset(p)

            // P-core / E-core bar grid
            if !cpu.perCore.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("CORES (\(cpu.perCore.count))")
                            .font(.system(size: 9, weight: .bold, design: p.mono))
                            .foregroundStyle(p.textMuted)
                        if cpu.performanceCoreCount > 0 || cpu.efficiencyCoreCount > 0 {
                            Text("\(cpu.performanceCoreCount)P · \(cpu.efficiencyCoreCount)E")
                                .font(.system(size: 9, weight: .semibold, design: p.mono))
                                .foregroundStyle(p.textSecondary)
                        }
                        Spacer()
                        Text(String(format: "Usr %.0f%% · Sys %.0f%% · Idle %.0f%%", cpu.userPercent, cpu.systemPercent, cpu.idlePercent))
                            .font(.system(size: 9.5, design: p.mono))
                            .foregroundStyle(p.textSecondary)
                    }
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(Array(cpu.perCore.prefix(32))) { core in
                            let barColor = core.isPerformanceCore ? p.blue : p.cyan
                            GeometryReader { g in
                                VStack(spacing: 0) {
                                    Spacer(minLength: 0)
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(barColor.opacity(0.85))
                                        .frame(height: max(3, g.size.height * CGFloat(core.usagePercent / 100.0)))
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .frame(height: 36)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .deckInset(p)
                }
            }

            Spacer(minLength: 0)

            HStack {
                Text(String(format: "Load %.2f · %.2f · %.2f", cpu.loadAverage1m, cpu.loadAverage5m, cpu.loadAverage15m))
                    .font(.system(size: 10.5, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                Spacer()
                Text("Up \(formatUptime(cpu.uptimeSeconds))")
                    .font(.system(size: 10.5, design: p.mono))
                    .foregroundStyle(p.textSecondary)
            }
        }
        .deckPanel(p, padding: 12)
    }

    // MARK: - GPU Card (100% Unprivileged — No MHz/W)

    private func gpuCard(p: OpsDeckPalette, gpu: GPUDetailSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                DeckSectionLabel(text: "GPU", color: p.purple, size: 10.5, isTitle: true)
                Text(String(format: "%.0f%%", gpu.utilizationPercent))
                    .font(.system(size: 17, weight: .bold, design: p.mono))
                    .foregroundStyle(p.textPrimary)
                Spacer(minLength: 4)
                Text(gpu.deviceName)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
            }

            HistorySparklineCanvas(
                values: vm.inspectorGPUHistory.isEmpty ? [gpu.utilizationPercent] : vm.inspectorGPUHistory,
                secondaryValues: nil,
                primaryColor: p.purple,
                secondaryColor: p.blue,
                gridColor: p.border,
                maxValue: 100
            )
            .frame(height: 62)
            .deckInset(p)

            if gpu.rendererPercent != nil || gpu.tilerPercent != nil {
                HStack(spacing: 6) {
                    if let r = gpu.rendererPercent {
                        DeckPill(text: String(format: "Renderer %.0f%%", r), color: p.purple, size: 9.5)
                    }
                    if let t = gpu.tilerPercent {
                        DeckPill(text: String(format: "Tiler %.0f%%", t), color: p.cyan, size: 9.5)
                    }
                }
            }

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("UNIFIED VRAM")
                        .font(.system(size: 9.5, weight: .bold, design: p.mono))
                        .foregroundStyle(p.textMuted)
                    Spacer()
                    Text(String(format: "%.1f / %.0f GB", gpu.vramUsedGB, gpu.vramTotalGB))
                        .font(.system(size: 10.5, weight: .semibold, design: p.mono))
                        .foregroundStyle(p.textPrimary)
                }
                InspectorMeterBar(fraction: gpu.vramUsedPercent / 100.0, color: p.purple, track: p.border, height: 6)
            }
        }
        .deckPanel(p, padding: 12)
    }

    // MARK: - Memory & Swap Card

    private func memoryCard(p: OpsDeckPalette, mem: MemoryDetailSnapshot) -> some View {
        let pressureColor: Color = {
            switch mem.pressureLevel {
            case .normal: return p.green
            case .warning: return p.amber
            case .critical: return p.red
            }
        }()

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                DeckSectionLabel(text: "MEMORY & SWAP", color: p.blue, size: 10.5, isTitle: true)
                Spacer()
                DeckPill(text: "Pressure: \(mem.pressureLevel.label)", color: pressureColor, size: 9.5)
            }

            HStack(alignment: .firstTextBaseline) {
                Text(String(format: "%.1f GB", mem.usedGB))
                    .font(.system(size: 17, weight: .bold, design: p.mono))
                    .foregroundStyle(p.textPrimary)
                Text(String(format: "/ %.0f GB (%.0f%%)", mem.totalGB, mem.usedPercent))
                    .font(.system(size: 11, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                Spacer()
            }

            // Stacked RAM breakdown bar
            GeometryReader { g in
                let total = max(1, mem.totalGB)
                HStack(spacing: 1) {
                    Rectangle().fill(p.blue).frame(width: max(0, g.size.width * CGFloat(mem.appGB / total)))
                    Rectangle().fill(p.purple).frame(width: max(0, g.size.width * CGFloat(mem.wiredGB / total)))
                    Rectangle().fill(p.cyan).frame(width: max(0, g.size.width * CGFloat(mem.compressedGB / total)))
                    Rectangle().fill(p.green.opacity(0.6)).frame(width: max(0, g.size.width * CGFloat(mem.cachedGB / total)))
                    Spacer(minLength: 0)
                }
                .background(p.border)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            .frame(height: 8)

            // Breakdown grid
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    memRow(p: p, dot: p.blue, label: "App", value: String(format: "%.1f GB", mem.appGB))
                    memRow(p: p, dot: p.purple, label: "Wired", value: String(format: "%.1f GB", mem.wiredGB))
                    memRow(p: p, dot: p.cyan, label: "Compressed", value: String(format: "%.1f GB", mem.compressedGB))
                }
                VStack(alignment: .leading, spacing: 3) {
                    memRow(p: p, dot: p.green, label: "Cached", value: String(format: "%.1f GB", mem.cachedGB))
                    memRow(p: p, dot: p.textSecondary, label: "Available", value: String(format: "%.1f GB", mem.availableGB))
                    memRow(p: p, dot: p.textMuted, label: "Free", value: String(format: "%.1f GB", mem.freeGB))
                }
            }

            Spacer(minLength: 0)

            // Swap bar (locked yellow/amber)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("SWAP")
                        .font(.system(size: 9.5, weight: .bold, design: p.mono))
                        .foregroundStyle(p.amber)
                    Spacer()
                    Text(String(format: "%.2f / %.1f GB", mem.swapUsedGB, mem.swapTotalGB))
                        .font(.system(size: 10.5, weight: .semibold, design: p.mono))
                        .foregroundStyle(p.textPrimary)
                }
                InspectorMeterBar(fraction: mem.swapPercent / 100.0, color: p.amber, track: p.border, height: 6)
            }
        }
        .deckPanel(p, padding: 12)
    }

    private func memRow(p: OpsDeckPalette, dot: Color, label: String, value: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(dot).frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(p.textSecondary)
            Spacer(minLength: 4)
            Text(value)
                .font(.system(size: 10.5, weight: .medium, design: p.mono))
                .foregroundStyle(p.textPrimary)
        }
    }

    // MARK: - Disks & Storage I/O Card

    private func disksCard(p: OpsDeckPalette, snap: NodeDetailTelemetrySnapshot) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                DeckSectionLabel(text: "DISKS & STORAGE I/O", color: p.blue, size: 10.5, isTitle: true)
                Spacer()
                Text(String(format: "R %.1f MB/s · W %.1f MB/s", snap.diskReadMBps, snap.diskWriteMBps))
                    .font(.system(size: 10, weight: .semibold, design: p.mono))
                    .foregroundStyle(p.textSecondary)
            }

            if snap.disks.isEmpty {
                Text("No mounted volumes reported.")
                    .font(.system(size: 11))
                    .foregroundStyle(p.textMuted)
            } else {
                VStack(spacing: 6) {
                    ForEach(Array(snap.disks.prefix(3))) { vol in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(vol.name)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(p.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Text(String(format: "%.0f / %.0f GB (%.0f%%)", vol.usedGB, vol.totalGB, vol.usedPercent))
                                    .font(.system(size: 10, design: p.mono))
                                    .foregroundStyle(p.textSecondary)
                            }
                            InspectorMeterBar(
                                fraction: vol.usedPercent / 100.0,
                                color: vol.usedPercent > 88 ? p.amber : p.blue,
                                track: p.border,
                                height: 5
                            )
                        }
                    }
                }
            }
        }
        .deckPanel(p, padding: 12)
    }

    // MARK: - Network Card

    private func networkCard(p: OpsDeckPalette, snap: NodeDetailTelemetrySnapshot) -> some View {
        let activeNet = snap.networkInterfaces.first(where: { $0.name == vm.selectedNetworkInterface })
            ?? snap.networkInterfaces.first

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                DeckSectionLabel(text: "NETWORK", color: p.blue, size: 10.5, isTitle: true)
                Spacer()
                if !snap.networkInterfaces.isEmpty {
                    Menu {
                        ForEach(snap.networkInterfaces) { iface in
                            Button("\(iface.name) · \(iface.displayName) (\(iface.linkType.badgeLabel))") {
                                vm.selectedNetworkInterface = iface.name
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(activeNet.map { "\($0.name) · \($0.linkType.badgeLabel)" } ?? "Interface")
                                .font(.system(size: 10, weight: .semibold, design: p.mono))
                                .foregroundStyle(p.blue)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(p.blue)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(p.blue.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }

            if let net = activeNet {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("DOWNLOAD")
                            .font(.system(size: 8.5, weight: .bold, design: p.mono))
                            .foregroundStyle(p.textMuted)
                        Text(formatRate(net.downloadBytesPerSec))
                            .font(.system(size: 13, weight: .bold, design: p.mono))
                            .foregroundStyle(p.blue)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("UPLOAD")
                            .font(.system(size: 8.5, weight: .bold, design: p.mono))
                            .foregroundStyle(p.textMuted)
                        Text(formatRate(net.uploadBytesPerSec))
                            .font(.system(size: 13, weight: .bold, design: p.mono))
                            .foregroundStyle(p.purple)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("SESSION")
                            .font(.system(size: 8.5, weight: .bold, design: p.mono))
                            .foregroundStyle(p.textMuted)
                        Text("↓ \(formatBytes(net.sessionDownloadBytes)) · ↑ \(formatBytes(net.sessionUploadBytes))")
                            .font(.system(size: 10, design: p.mono))
                            .foregroundStyle(p.textSecondary)
                    }
                }

                let peak = max(1.0, (vm.inspectorNetDLHistory + vm.inspectorNetULHistory).max() ?? 10.0)
                HistorySparklineCanvas(
                    values: vm.inspectorNetDLHistory.isEmpty ? [net.downloadBytesPerSec / 1_048_576.0] : vm.inspectorNetDLHistory,
                    secondaryValues: vm.inspectorNetULHistory.isEmpty ? [net.uploadBytesPerSec / 1_048_576.0] : vm.inspectorNetULHistory,
                    primaryColor: p.blue,
                    secondaryColor: p.purple,
                    gridColor: p.border,
                    maxValue: peak * 1.15
                )
                .frame(maxHeight: .infinity, alignment: .bottom)
                .frame(minHeight: 46)
                .deckInset(p)
            } else {
                Text("No active network interfaces.")
                    .font(.system(size: 11))
                    .foregroundStyle(p.textMuted)
            }
        }
        .deckPanel(p, padding: 12)
        .frame(maxHeight: .infinity)
    }

    // MARK: - Processes Card

    private func processesCard(p: OpsDeckPalette, snap: NodeDetailTelemetrySnapshot) -> some View {
        let canControl = node.isLocal || snap.remoteProcessControlAllowed
        let filtered = filteredProcesses(snap.processes)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                DeckSectionLabel(text: "PROCESSES (\(filtered.count))", color: p.blue, size: 10.5, isTitle: true)

                TextField("Filter name, PID, user…", text: $processSearch)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .frame(maxWidth: 190)

                Picker("Sort", selection: $processSort) {
                    ForEach(ProcessSortField.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 190)

                Button {
                    treeMode.toggle()
                } label: {
                    Text(treeMode ? "Tree" : "Flat")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(treeMode ? p.blue : p.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(treeMode ? p.blue.opacity(0.14) : p.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(treeMode ? p.blue.opacity(0.5) : p.border, lineWidth: 1))
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                DeckPill(
                    text: canControl ? (node.isLocal ? "Local Control" : "Remote Opt-In") : "Read-Only Remote",
                    color: canControl ? p.green : p.textMuted,
                    size: 9
                )
            }

            if let msg = vm.inspectorProcessActionResult {
                Text(msg)
                    .font(.system(size: 10.5))
                    .foregroundStyle(p.amber)
                    .lineLimit(1)
            }

            // Table Header
            HStack(spacing: 6) {
                Text("PID").frame(width: 46, alignment: .trailing)
                Text("Program").frame(width: 115, alignment: .leading)
                Text("Command").frame(maxWidth: .infinity, alignment: .leading)
                Text("Thr").frame(width: 32, alignment: .trailing)
                Text("User").frame(width: 72, alignment: .leading)
                Text("Mem").frame(width: 58, alignment: .trailing)
                Text("CPU%").frame(width: 48, alignment: .trailing)
                Text("Action").frame(width: 84, alignment: .center)
            }
            .font(.system(size: 9.5, weight: .bold, design: p.mono))
            .foregroundStyle(p.textMuted)
            .padding(.horizontal, 8)

            // Process List
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(filtered) { proc in
                        HStack(spacing: 6) {
                            Text("\(proc.pid)")
                                .font(.system(size: 10.5, design: p.mono))
                                .foregroundStyle(p.textSecondary)
                                .frame(width: 46, alignment: .trailing)

                            Text(treeMode && proc.parentPID > 1 ? "└ \(proc.program)" : proc.program)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(p.textPrimary)
                                .lineLimit(1)
                                .frame(width: 115, alignment: .leading)

                            Text(proc.command)
                                .font(.system(size: 10, design: p.mono))
                                .foregroundStyle(p.textMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            Text("\(proc.threads)")
                                .font(.system(size: 10.5, design: p.mono))
                                .foregroundStyle(p.textSecondary)
                                .frame(width: 32, alignment: .trailing)

                            Text(proc.user)
                                .font(.system(size: 10.5))
                                .foregroundStyle(p.textSecondary)
                                .lineLimit(1)
                                .frame(width: 72, alignment: .leading)

                            Text(formatMemMB(proc.memoryMB))
                                .font(.system(size: 10.5, design: p.mono))
                                .foregroundStyle(p.textPrimary)
                                .frame(width: 58, alignment: .trailing)

                            Text(String(format: "%.1f%%", proc.cpuPercent))
                                .font(.system(size: 10.5, weight: .semibold, design: p.mono))
                                .foregroundStyle(proc.cpuPercent > 50 ? p.amber : p.blue)
                                .frame(width: 48, alignment: .trailing)

                            HStack(spacing: 4) {
                                Button {
                                    pendingAction = PendingProcessAction(process: proc, signal: .terminate)
                                } label: {
                                    Text("Term")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .lineLimit(1)
                                        .fixedSize()
                                        .foregroundStyle(canControl ? p.amber : p.textMuted)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(canControl ? p.amber.opacity(0.12) : p.surface)
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                }
                                .buttonStyle(.plain)
                                .disabled(!canControl)

                                Button {
                                    pendingAction = PendingProcessAction(process: proc, signal: .kill)
                                } label: {
                                    Text("Kill")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .lineLimit(1)
                                        .fixedSize()
                                        .foregroundStyle(canControl ? p.red : p.textMuted)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(canControl ? p.red.opacity(0.12) : p.surface)
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                }
                                .buttonStyle(.plain)
                                .disabled(!canControl)
                            }
                            .frame(width: 84, alignment: .center)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(p.surface.opacity(0.65))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
        }
        .deckPanel(p, padding: 12)
        .frame(maxHeight: .infinity)
    }

    // MARK: - V1 / Unavailable Fallback Panel

    private func fallbackPanel(p: OpsDeckPalette) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 20))
                    .foregroundStyle(p.blue)
                VStack(alignment: .leading, spacing: 3) {
                    Text(vm.inspectorNotice ?? "Connecting to \(node.effectiveName) for live System Inspector…")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                    Text("Summary telemetry remains available from lightweight fleet polling.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.textSecondary)
                }
            }

            HStack(spacing: 12) {
                summaryTile(p: p, title: "CPU", value: "\(Int(node.telemetry.cpuPercent.rounded()))%", frac: node.telemetry.cpuPercent / 100.0, color: p.blue)
                summaryTile(p: p, title: "RAM", value: String(format: "%.1f / %.0f GB", node.telemetry.ramUsedGB, node.telemetry.ramTotalGB), frac: node.telemetry.ramUsedGB / max(1, node.telemetry.ramTotalGB), color: p.blue)
                summaryTile(p: p, title: "SWAP", value: String(format: "%.1f GB", node.telemetry.swapUsedGB), frac: node.telemetry.swapTotalGB > 0 ? node.telemetry.swapUsedGB / node.telemetry.swapTotalGB : 0, color: p.amber)
                summaryTile(p: p, title: "GPU", value: "\(Int(node.telemetry.gpuPercent.rounded()))%", frac: node.telemetry.gpuPercent / 100.0, color: p.purple)
            }

            Spacer()
        }
        .deckPanel(p, padding: 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func summaryTile(p: OpsDeckPalette, title: String, value: String, frac: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 10, weight: .bold, design: p.mono))
                .foregroundStyle(color)
            Text(value)
                .font(.system(size: 15, weight: .bold, design: p.mono))
                .foregroundStyle(p.textPrimary)
            InspectorMeterBar(fraction: frac, color: color, track: p.border, height: 6)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .deckInset(p)
    }

    // MARK: - Helpers

    private func filteredProcesses(_ list: [ProcessEntry]) -> [ProcessEntry] {
        let q = processSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = q.isEmpty ? list : list.filter {
            $0.program.lowercased().contains(q)
                || $0.command.lowercased().contains(q)
                || $0.user.lowercased().contains(q)
                || "\($0.pid)".contains(q)
        }
        let sorted: [ProcessEntry]
        switch processSort {
        case .cpu: sorted = base.sorted { $0.cpuPercent > $1.cpuPercent }
        case .memory: sorted = base.sorted { $0.memoryMB > $1.memoryMB }
        case .pid: sorted = base.sorted { $0.pid < $1.pid }
        case .name: sorted = base.sorted { $0.program.localizedCaseInsensitiveCompare($1.program) == .orderedAscending }
        }
        if treeMode {
            return sorted.sorted { $0.parentPID == $1.parentPID ? $0.pid < $1.pid : $0.parentPID < $1.parentPID }
        }
        return sorted
    }

    private func formatUptime(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let mins = (total % 3600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(mins)m" }
        return "\(mins)m"
    }

    private func formatRate(_ bytesPerSec: Double) -> String {
        if bytesPerSec >= 1_048_576 {
            return String(format: "%.1f MB/s", bytesPerSec / 1_048_576.0)
        }
        if bytesPerSec >= 1024 {
            return String(format: "%.0f KB/s", bytesPerSec / 1024.0)
        }
        return String(format: "%.0f B/s", bytesPerSec)
    }

    private func formatBytes(_ bytes: UInt64) -> String {
        let d = Double(bytes)
        if d >= 1_073_741_824 { return String(format: "%.1f GB", d / 1_073_741_824.0) }
        if d >= 1_048_576 { return String(format: "%.0f MB", d / 1_048_576.0) }
        if d >= 1024 { return String(format: "%.0f KB", d / 1024.0) }
        return "\(bytes) B"
    }

    private func formatMemMB(_ mb: Double) -> String {
        if mb >= 1024 { return String(format: "%.1f GB", mb / 1024.0) }
        return String(format: "%.0f MB", mb)
    }
}

/// High-frame-rate SwiftUI Canvas + Metal (.drawingGroup()) rolling history sparkline.
private struct HistorySparklineCanvas: View {
    let values: [Double]
    let secondaryValues: [Double]?
    let primaryColor: Color
    let secondaryColor: Color
    let gridColor: Color
    let maxValue: Double

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            guard w > 4, h > 4 else { return }

            // Subtle horizontal grid lines
            for step in [0.25, 0.5, 0.75] {
                let y = h * (1.0 - step)
                var grid = Path()
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: w, y: y))
                context.stroke(grid, with: .color(gridColor.opacity(0.6)), lineWidth: 0.5)
            }

            drawSeries(values, color: primaryColor, fill: true, in: &context, size: size)
            if let secondaryValues, !secondaryValues.isEmpty {
                drawSeries(secondaryValues, color: secondaryColor, fill: false, in: &context, size: size)
            }
        }
        .drawingGroup()
    }

    private func drawSeries(_ pts: [Double], color: Color, fill: Bool, in context: inout GraphicsContext, size: CGSize) {
        guard !pts.isEmpty else { return }
        let cap = max(1.0, maxValue)
        let w = size.width
        let h = size.height
        let stepX = pts.count > 1 ? w / CGFloat(pts.count - 1) : w

        var line = Path()
        for (i, v) in pts.enumerated() {
            let x = CGFloat(i) * stepX
            let clamped = min(cap, max(0, v))
            let y = h - CGFloat(clamped / cap) * (h - 6) - 3
            if i == 0 {
                line.move(to: CGPoint(x: x, y: y))
            } else {
                line.addLine(to: CGPoint(x: x, y: y))
            }
        }

        if fill {
            var area = line
            area.addLine(to: CGPoint(x: w, y: h))
            area.addLine(to: CGPoint(x: 0, y: h))
            area.closeSubpath()
            context.fill(
                area,
                with: .linearGradient(
                    Gradient(colors: [color.opacity(0.32), color.opacity(0.02)]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: 0, y: h)
                )
            )
        }
        context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
    }
}


private struct InspectorMeterBar: View {
    let fraction: Double
    let color: Color
    let track: Color
    let height: CGFloat

    var body: some View {
        let clamped = min(1.0, max(0.0, fraction))
        GeometryReader { g in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height / 2)
                    .fill(track)
                RoundedRectangle(cornerRadius: height / 2)
                    .fill(color)
                    .frame(width: max(clamped > 0 ? 3 : 0, g.size.width * CGFloat(clamped)))
            }
        }
        .frame(height: height)
    }
}
