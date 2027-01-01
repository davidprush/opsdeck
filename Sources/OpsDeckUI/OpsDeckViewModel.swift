import Foundation
import SwiftUI
import AppKit
import OpsDeckCore
import OpsDeckLink
import OpsDeckNode
import OpsDeckRoles
import OpsDeckHealth
import OpsDeckAssistant

@Observable
@MainActor
public final class OpsDeckViewModel {
    public var activeTab: OpsDeckTab
    public var themeMode: OpsDeckThemeMode
    /// The macOS appearance, which System follows.
    public var systemIsDark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    @ObservationIgnored private var appearanceObservation: NSKeyValueObservation?
    public var showHiveDeckTile: Bool

    /// The fleet node itself, shared with opsdeckctl. This class adds what the window needs.
    private let node: FleetNodeController
    private var controlServer: ControlServer?

    public private(set) var nodes: [FleetNode] {
        get { node.nodes }
        set { node.nodes = newValue }
    }
    public internal(set) var rolePlan: RolePlanSnapshot {
        get { node.rolePlan }
        set { node.rolePlan = newValue }
    }
    public private(set) var events: [FleetEvent] {
        get { node.events }
        set { node.events = newValue }
    }
    public var fleetEpoch: UInt64 { node.fleetEpoch }
    public var alerts: [FleetAlert] { node.alerts }
    public var discoveredPeers: [DiscoveredPeer] { node.discoveredPeers }
    public var hiveDeckStatus: HiveDeckSwarmStatus = .unavailable

    // Interactive sheet / confirmation state
    public var showAddMacSheet: Bool = false
    public var showHeadlessSetupSheet: Bool = false
    public var pairErrorIsTimeout: Bool = false

    // MARK: - Protocol v2 System Inspector State (On-Demand Only)
    public var inspectedNodeID: String? = nil
    public var inspectorRefreshInterval: InspectorRefreshInterval = .s1
    public var inspectorPaused: Bool = false
    public var inspectorSnapshot: NodeDetailTelemetrySnapshot? = nil
    public var inspectorNotice: String? = nil
    public var inspectorCPUHistory: [Double] = []
    public var inspectorGPUHistory: [Double] = []
    public var inspectorNetDLHistory: [Double] = []
    public var inspectorNetULHistory: [Double] = []
    public var selectedNetworkInterface: String? = nil
    public var inspectorProcessActionResult: String? = nil
    @ObservationIgnored private var inspectorTask: Task<Void, Never>?
    public var pendingRoleAction: RolePlanAction? = nil
    public var pendingRemoveNode: FleetNode? = nil
    public var pendingResetConfirmation: Bool = false
    public var renamingNode: FleetNode? = nil
    public var editingAddressesNode: FleetNode? = nil

    public func setOrderedAddresses(_ addresses: [String], for peerID: String) {
        node.setOrderedAddresses(addresses, for: peerID)
    }

    public func orderedAddresses(for peerID: String) -> [String] {
        node.orderedAddresses(for: peerID)
    }

    public var planningMoveNode: FleetNode? = nil

    // Add Mac form state (kept on error per usability contract)
    public var pairHostInput: String = ""
    public var pairPortInput: String = "\(OpsDeckConstants.defaultPort)"
    public var pairCodeInput: String = ""
    public var pairFingerprintInput: String = ""
    public var pairErrorMessage: String? = nil
    public var isPairingInFlight: Bool = false

    public let isFixtureMode: Bool
    public var localNodeID: String { node.localNodeID }
    public var localIdentity: NodeIdentity { node.localIdentity }
    public var localPairingCode: String { node.pairingCode }
    public var listeningPort: UInt16 { node.listeningPort }

    public let assistant: AdvisoryCoordinator

    /// The look that is drawn. Never System.
    public var resolvedTheme: OpsDeckThemeMode {
        themeMode.resolved(systemIsDark: systemIsDark)
    }

    public var palette: OpsDeckPalette {
        OpsDeckPalette.forMode(resolvedTheme)
    }

    public var onlineCount: Int {
        nodes.filter(\.isOnline).count
    }

    /// Roles that only an unavailable Mac has. The Assistant uses the same rule.
    public var heldRoles: [HeldRoleItem] {
        node.heldRoles
    }

    var heldRolesEvent: String {
        heldRoles.isEmpty ? "No held roles to plan" : "\(heldRoles.count) held \(heldRoles.count == 1 ? "role" : "roles") ready to plan"
    }

    public var canUndo: Bool {
        !node.undoStack.isEmpty
    }

    public var activeLinkTypes: [LinkType] {
        var found: [LinkType] = []
        for n in nodes where n.linkType != .loopback && n.linkType != .unknown {
            if !found.contains(n.linkType) { found.append(n.linkType) }
        }
        for k in InterfaceClassifier.activeNonLoopbackLinkTypes() where !found.contains(k) {
            found.append(k)
        }
        if found.isEmpty {
            return [.thunderbolt, .ethernet, .wifi]
        }
        return found.sorted { $0.priority < $1.priority }
    }

    public var advisory: AssistantAdvisoryReport? {
        assistant.report
    }

    public var allowRemoteProcessControl: Bool {
        node.allowRemoteProcessControl
    }

    public func setAllowRemoteProcessControl(_ allowed: Bool) {
        node.setAllowRemoteProcessControl(allowed)
    }

    public var inspectedNode: FleetNode? {
        guard let id = inspectedNodeID else { return nil }
        return nodes.first(where: { $0.id == id })
    }

    public var fleetBanner: FleetBanner {
        node.fleetBanner
    }

    /// With a claim, opsdeckctl on this Mac can also use this node.
    public init(
        useFixture: Bool = false,
        initialTab: OpsDeckTab = .fleet,
        initialTheme: OpsDeckThemeMode = .system,
        stateDirectory: URL? = nil,
        preferredPort: UInt16 = OpsDeckConstants.defaultPort,
        assistant: AdvisoryCoordinator = AdvisoryCoordinator(),
        claim: NodeClaim? = nil,
        onPortOccupied: (@MainActor (String) -> Void)? = nil
    ) {
        self.assistant = assistant
        self.isFixtureMode = useFixture
        self.activeTab = initialTab
        self.themeMode = initialTheme
        self.showHiveDeckTile = true
        self.node = FleetNodeController(
            stateDirectory: stateDirectory,
            preferredPort: preferredPort,
            isLive: !useFixture
        )

        if useFixture {
            loadFixtureFleet()
        } else {
            startLiveFleet(claim: claim, onPortOccupied: onPortOccupied)
        }

        node.onStateChange = { [weak self] in self?.updateAssistant() }
        node.recomputeDerivedState()
    }

    private func startLiveFleet(claim: NodeClaim?, onPortOccupied: (@MainActor (String) -> Void)?) {
        var state = node.store.load()
        if state.themeSystemMoved != true {
            state.moveSavedThemeToSystemOnce()
            node.save { $0.moveSavedThemeToSystemOnce() }
        }
        if let savedTheme = OpsDeckThemeMode(rawValue: state.themeModeRaw) {
            self.themeMode = savedTheme
        }
        self.showHiveDeckTile = state.showHiveDeckTile
        self.hiveDeckStatus = HiveDeckStatusBridge.probe()

        let startNode: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            do {
                try self.node.start()
                if let claim {
                    self.controlServer = try ControlServer(node: self.node, kind: .windowed, claim: claim)
                }
            } catch {
                self.node.appendEvent("Listener warning: \(error.localizedDescription)", tone: .warning)
            }
        }

        if let onPortOccupied {
            let port = node.listeningPort
            Task { @MainActor in
                if case .opsDeck(let name) = await NodePort.occupantAsync(of: port, timeoutSeconds: 0.8) {
                    onPortOccupied(name)
                    return
                }
                startNode()
            }
        } else {
            startNode()
        }
    }

    private func loadFixtureFleet() {
        let now = Date()
        let macStudioID = localNodeID
        let macBookProID = "fixture-macbook-pro"
        let macBookAirID = "fixture-macbook-air"

        let studio = FleetNode(
            id: macStudioID,
            displayName: "Mac Studio",
            chipName: "M2 Ultra",
            coreSummary: "M2 Ultra · 24C",
            hardwareSummary: "Thunderbolt 4 · Wi-Fi 6E · 192 GB unified",
            memoryTotalGB: 192,
            hostAddress: "127.0.0.1",
            port: OpsDeckConstants.defaultPort,
            linkType: .thunderbolt,
            linkDetail: "TB to MacBook Pro, MacBook Air",
            linkRTTMs: 0.4,
            tlsFingerprint: localIdentity.tlsFingerprint,
            publicKeyBase64: localIdentity.publicKeyBase64,
            isLocal: true,
            reachability: .online,
            consecutiveMisses: 0,
            lastSeen: now,
            telemetry: NodeTelemetrySnapshot(
                cpuPercent: 8,
                ramUsedGB: 92,
                ramTotalGB: 192,
                swapUsedGB: 0,
                swapTotalGB: 2,
                gpuPercent: 31,
                thermal: .nominal,
                uptimeSeconds: 4 * 86400 + 4 * 3600,
                volumes: [MountedVolumeInfo(name: "Macintosh HD", mountPath: "/", totalGB: 2000, availableGB: 1180)],
                sampledAt: now
            )
        )

        let mbp = FleetNode(
            id: macBookProID,
            displayName: "MacBook Pro",
            chipName: "M3 Max",
            coreSummary: "M3 Max · 40C",
            hardwareSummary: "Thunderbolt 4 · Wi-Fi 6E · 64 GB unified",
            memoryTotalGB: 64,
            hostAddress: "macbook-pro.local",
            port: OpsDeckConstants.defaultPort,
            linkType: .ethernet,
            linkDetail: "via ETHERNET to Mac Studio",
            linkRTTMs: 0.6,
            tlsFingerprint: "a1b2c3d4e5f60718293a4b5c6d7e8f90",
            publicKeyBase64: "",
            isLocal: false,
            reachability: .online,
            consecutiveMisses: 0,
            lastSeen: now,
            telemetry: NodeTelemetrySnapshot(
                cpuPercent: 19,
                ramUsedGB: 29,
                ramTotalGB: 64,
                swapUsedGB: 0.2,
                swapTotalGB: 2,
                gpuPercent: 42,
                thermal: .nominal,
                uptimeSeconds: 4 * 86400 + 4 * 3600,
                volumes: [MountedVolumeInfo(name: "Macintosh HD", mountPath: "/", totalGB: 1000, availableGB: 490)],
                sampledAt: now
            )
        )

        let mba = FleetNode(
            id: macBookAirID,
            displayName: "MacBook Air",
            chipName: "M2",
            coreSummary: "M2 · 10C",
            hardwareSummary: "Thunderbolt 3 · Wi-Fi 6 · 16 GB unified",
            memoryTotalGB: 16,
            hostAddress: "macbook-air.local",
            port: OpsDeckConstants.defaultPort,
            linkType: .wifi,
            linkDetail: "via Wi-Fi to Mac Studio",
            linkRTTMs: 0,
            tlsFingerprint: "90817263544536271809aabbccddeeff",
            publicKeyBase64: "",
            isLocal: false,
            reachability: .unavailable,
            consecutiveMisses: 3,
            lastSeen: now.addingTimeInterval(-12 * 60),
            telemetry: NodeTelemetrySnapshot(ramTotalGB: 16)
        )

        self.nodes = [studio, mbp, mba]

        let rWorkstation = FleetRole(id: "role-workstation", name: "Workstation", roleClass: .pinned)
        let rLibrary = FleetRole(id: "role-library", name: "Library host", roleClass: .service)
        let rCollector = FleetRole(id: "role-collector", name: "Fleet collector", roleClass: .service)
        let rAppHost = FleetRole(id: "role-apphost", name: "App host", roleClass: .service)
        let rLocalModels = FleetRole(id: "role-models", name: "Local models", roleClass: .pinned)
        let rRemote = FleetRole(id: "role-remote", name: "Remote access", roleClass: .client)
        let rMedia = FleetRole(id: "role-media", name: "Media production", roleClass: .capability)

        self.rolePlan = RolePlanSnapshot(
            roles: [rWorkstation, rLibrary, rCollector, rAppHost, rLocalModels, rRemote, rMedia],
            assignments: [
                rWorkstation.id: [macStudioID],
                rLibrary.id: [macStudioID, macBookAirID],
                rCollector.id: [macStudioID],
                rAppHost.id: [macBookProID, macBookAirID],
                rLocalModels.id: [macStudioID, macBookProID],
                rRemote.id: [macStudioID, macBookProID],
                rMedia.id: [macBookProID]
            ]
        )

        self.hiveDeckStatus = HiveDeckSwarmStatus(
            isAvailable: true,
            appURL: URL(fileURLWithPath: "/Applications/HiveDeck.app"),
            summary: "Swarm linked · read-only status",
            linkedPeerCount: 2
        )

        self.events = [
            FleetEvent(timestamp: now.addingTimeInterval(-12 * 60), message: "MacBook Air unavailable · greyed", tone: .warning),
            FleetEvent(timestamp: now.addingTimeInterval(-11 * 60), message: heldRolesEvent, tone: .info),
            FleetEvent(timestamp: now.addingTimeInterval(-3600), message: "App host planned on MacBook Pro", tone: .success),
            FleetEvent(timestamp: now.addingTimeInterval(-3 * 3600), message: "MacBook Air linked · 6-digit code", tone: .success),
            FleetEvent(timestamp: now.addingTimeInterval(-86400), message: "MacBook Pro linked · fleet of 3", tone: .success),
            FleetEvent(timestamp: now.addingTimeInterval(-87000), message: "Label rename synced to fleet", tone: .info)
        ]
    }

    public func stopTimers() {
        inspectorTask?.cancel()
        inspectorTask = nil
        assistant.stop()
        controlServer?.stop()
        node.stop()
    }

    private func updateAssistant() {
        assistant.update(nodes: nodes, rolePlan: rolePlan, alerts: alerts)
    }

    public func refreshAdvisory() {
        assistant.update(nodes: nodes, rolePlan: rolePlan, alerts: alerts, refresh: true)
    }

    // MARK: - Role Plan Actions (All confirmed with [y/n] & Undoable)

    public func requestRoleAction(_ action: RolePlanAction) {
        pendingRoleAction = action
    }

    public func confirmPendingRoleAction() {
        guard let action = pendingRoleAction else { return }
        pendingRoleAction = nil
        node.applyRoleAction(action)
    }

    public func cancelPendingRoleAction() {
        pendingRoleAction = nil
    }

    public func defineRole(name: String, roleClass: RoleClass, notes: String = "") {
        node.defineRole(name: name, roleClass: roleClass, notes: notes)
    }

    public func deleteRole(roleID: String) {
        node.deleteRole(roleID: roleID)
    }

    /// Undoes the last role change or Mac removal.
    public func undoLastRoleChange() {
        node.undoLastChange()
    }

    // MARK: - Fleet Membership & Labels

    public func renameNode(_ target: FleetNode, to newLabel: String) {
        node.renameNode(target, to: newLabel)
    }

    public func confirmRemoveNode(_ target: FleetNode) {
        pendingRemoveNode = nil
        node.removeNode(target)
    }

    public func confirmResetLocalFleet() {
        pendingResetConfirmation = false
        node.resetFleet()
    }

    public func regeneratePairingCode() {
        node.rotatePairingCode()
    }

    public func submitPairMac() async {
        pairErrorMessage = nil
        pairErrorIsTimeout = false
        let host = pairHostInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = pairCodeInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let port = UInt16(pairPortInput.trimmingCharacters(in: .whitespacesAndNewlines)) ?? OpsDeckConstants.defaultPort
        let fp = pairFingerprintInput.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !host.isEmpty else {
            pairErrorMessage = "Enter a hostname or IP address (e.g. macbook-pro.local)."
            return
        }
        guard PairingCodeAuth.isValidSixDigitCode(code) else {
            pairErrorMessage = "Enter the 6-digit numeric pairing code shown in Settings → Pairing on the other Mac."
            return
        }
        guard node.canLink else {
            pairErrorMessage = "Pairing is unavailable in static fixture mode."
            return
        }

        isPairingInFlight = true
        defer { isPairingInFlight = false }

        do {
            try await node.link(
                host: host,
                port: port,
                code: code,
                expectedFingerprint: fp.isEmpty ? nil : fp
            )
            pairCodeInput = ""
            pairFingerprintInput = ""
            showAddMacSheet = false
        } catch let pairErr as OpsDeckPairingError {
            pairErrorMessage = pairErr.localizedDescription
            if case .timeout = pairErr {
                pairErrorIsTimeout = true
            }
        } catch {
            // Keep host/port/code input so user can correct without retyping
            pairErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Alerts & Optional HiveDeck Bridge

    public func acknowledgeAlert(_ alert: FleetAlert) {
        node.acknowledgeAlerts([alert.id])
    }

    public func acknowledgeAllAlerts() {
        node.acknowledgeAlerts(alerts.map(\.id))
    }

    public func openHiveDeck() {
        guard let url = hiveDeckStatus.appURL else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Keeps systemIsDark current while the app runs. The windows never pin the app's own appearance, so it is that of macOS.
    public func followSystemAppearance(of app: NSApplication) {
        appearanceObservation = app.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak self] app, _ in
            MainActor.assumeIsolated {
                self?.systemIsDark = app.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            }
        }
    }

    public func setTheme(_ mode: OpsDeckThemeMode) {
        themeMode = mode
        node.save { $0.themeModeRaw = mode.rawValue }
    }

    public func setShowHiveDeckTile(_ enabled: Bool) {
        showHiveDeckTile = enabled
        node.save { $0.showHiveDeckTile = enabled }
    }

    // MARK: - Protocol v2 On-Demand System Inspector

    public func openInspector(for nodeID: String) {
        guard nodes.contains(where: { $0.id == nodeID }) else { return }
        inspectorTask?.cancel()
        inspectorTask = nil
        inspectedNodeID = nodeID
        inspectorPaused = false
        inspectorNotice = nil
        inspectorProcessActionResult = nil
        inspectorCPUHistory = []
        inspectorGPUHistory = []
        inspectorNetDLHistory = []
        inspectorNetULHistory = []
        selectedNetworkInterface = nil

        if isFixtureMode {
            seedFixtureInspector(for: nodeID)
            return
        }

        startInspectorPolling(for: nodeID)
    }

    public func closeInspector() {
        inspectorTask?.cancel()
        inspectorTask = nil
        inspectedNodeID = nil
        inspectorNotice = nil
        inspectorProcessActionResult = nil
    }

    public func setInspectorRefresh(_ interval: InspectorRefreshInterval) {
        inspectorRefreshInterval = interval
        if let id = inspectedNodeID, !isFixtureMode {
            startInspectorPolling(for: id)
        }
    }

    public func toggleInspectorPause() {
        inspectorPaused.toggle()
    }

    public func runLocalDoctor() -> DoctorReport {
        NodeDoctor.run(port: listeningPort)
    }

    public func performProcessAction(pid: Int32, signal: ProcessSignal, on nodeID: String) async {
        if isFixtureMode {
            inspectorProcessActionResult = "Demo mode: \(signal.label) simulated for PID \(pid)."
            return
        }
        let outcome = await node.performProcessAction(pid: pid, signal: signal, on: nodeID)
        if outcome.accepted {
            inspectorProcessActionResult = "\(signal.label) sent to PID \(pid)."
        } else {
            inspectorProcessActionResult = outcome.reason ?? "Process action was not permitted."
        }
    }

    private func startInspectorPolling(for nodeID: String) {
        inspectorTask?.cancel()
        let interval = inspectorRefreshInterval.seconds
        inspectorTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.inspectedNodeID == nodeID else { break }
                if !self.inspectorPaused {
                    await self.pollInspectorOnce(for: nodeID)
                }
                try? await Task.sleep(for: .milliseconds(Int(interval * 1000)))
            }
        }
    }

    public func pollInspectorOnce(for nodeID: String) async {
        let result = await node.requestDetailTelemetry(for: nodeID)
        guard inspectedNodeID == nodeID else { return }
        switch result {
        case .snapshot(let snap):
            inspectorSnapshot = snap
            inspectorNotice = nil
            appendHistory(from: snap)
        case .unsupportedPeer(let msg):
            inspectorSnapshot = nil
            inspectorNotice = msg
        case .unavailable(let msg):
            inspectorNotice = msg
        }
    }

    private func appendHistory(from snap: NodeDetailTelemetrySnapshot) {
        let maxPoints = 60
        inspectorCPUHistory.append(snap.cpu.totalPercent)
        if inspectorCPUHistory.count > maxPoints { inspectorCPUHistory.removeFirst() }

        inspectorGPUHistory.append(snap.gpu.utilizationPercent)
        if inspectorGPUHistory.count > maxPoints { inspectorGPUHistory.removeFirst() }

        if selectedNetworkInterface == nil || !snap.networkInterfaces.contains(where: { $0.name == selectedNetworkInterface }) {
            selectedNetworkInterface = snap.networkInterfaces.first?.name
        }
        let activeNet = snap.networkInterfaces.first(where: { $0.name == selectedNetworkInterface }) ?? snap.networkInterfaces.first
        inspectorNetDLHistory.append((activeNet?.downloadBytesPerSec ?? 0) / 1_048_576.0)
        if inspectorNetDLHistory.count > maxPoints { inspectorNetDLHistory.removeFirst() }
        inspectorNetULHistory.append((activeNet?.uploadBytesPerSec ?? 0) / 1_048_576.0)
        if inspectorNetULHistory.count > maxPoints { inspectorNetULHistory.removeFirst() }
    }

    private func seedFixtureInspector(for nodeID: String) {
        guard let target = nodes.first(where: { $0.id == nodeID }) else { return }
        let isLocal = target.isLocal
        let pCount = isLocal ? 16 : 12
        let eCount = isLocal ? 8 : 4
        var cores: [CoreUsageSample] = []
        for i in 0..<(pCount + eCount) {
            let isP = i < pCount
            let baseVal = isP ? (isLocal ? 34.0 : 24.0) : (isLocal ? 16.0 : 12.0)
            let wave = Double(((i * 19 + 7) % 29) - 10)
            cores.append(CoreUsageSample(id: i, isPerformanceCore: isP, usagePercent: max(3, min(96, baseVal + wave))))
        }

        let cpu = CPUDetailSnapshot(
            totalPercent: target.telemetry.cpuPercent > 0 ? target.telemetry.cpuPercent : 28.4,
            userPercent: 21.6,
            systemPercent: 6.8,
            idlePercent: 71.6,
            perCore: cores,
            performanceCoreCount: pCount,
            efficiencyCoreCount: eCount,
            loadAverage1m: isLocal ? 2.48 : 1.72,
            loadAverage5m: isLocal ? 2.15 : 1.54,
            loadAverage15m: isLocal ? 1.94 : 1.38,
            uptimeSeconds: target.telemetry.uptimeSeconds > 0 ? target.telemetry.uptimeSeconds : 14 * 86400 + 6 * 3600,
            chipName: target.chipName,
            coreSummary: target.coreSummary,
            thermal: target.telemetry.thermal,
            hasBattery: !isLocal,
            batteryPercent: isLocal ? nil : 94,
            batteryCharging: isLocal ? nil : true
        )

        let gpu = GPUDetailSnapshot(
            utilizationPercent: target.telemetry.gpuPercent > 0 ? target.telemetry.gpuPercent : 34.0,
            rendererPercent: 31.0,
            tilerPercent: 18.0,
            vramUsedGB: isLocal ? 18.4 : 9.2,
            vramTotalGB: max(12, target.memoryTotalGB * 0.75),
            deviceName: "\(target.chipName) GPU"
        )

        let memTotal = target.memoryTotalGB
        let memUsed = target.telemetry.ramUsedGB > 0 ? target.telemetry.ramUsedGB : memTotal * 0.42
        let memory = MemoryDetailSnapshot(
            totalGB: memTotal,
            usedGB: memUsed,
            appGB: memUsed * 0.62,
            wiredGB: memUsed * 0.24,
            compressedGB: memUsed * 0.14,
            cachedGB: max(2.4, (memTotal - memUsed) * 0.35),
            availableGB: max(1, memTotal - memUsed),
            freeGB: max(0.8, (memTotal - memUsed) * 0.65),
            swapUsedGB: target.telemetry.swapUsedGB > 0 ? target.telemetry.swapUsedGB : 0.4,
            swapTotalGB: max(2.0, target.telemetry.swapTotalGB),
            pressureLevel: .normal
        )

        let disks = [
            DiskVolumeDetail(name: "Macintosh HD", mountPath: "/", totalGB: 2000, availableGB: 1240, readMBps: 42.6, writeMBps: 18.4),
            DiskVolumeDetail(name: "Project Scratch", mountPath: "/Volumes/Scratch", totalGB: 4000, availableGB: 2890, readMBps: 12.1, writeMBps: 4.8)
        ]

        let nets = [
            NetworkInterfaceDetail(name: "en0", displayName: "Ethernet", linkType: .ethernet, isUp: true, downloadBytesPerSec: 18_400_000, uploadBytesPerSec: 6_200_000, sessionDownloadBytes: 1_840_000_000, sessionUploadBytes: 620_000_000),
            NetworkInterfaceDetail(name: "en1", displayName: "Wi-Fi", linkType: .wifi, isUp: true, downloadBytesPerSec: 2_100_000, uploadBytesPerSec: 840_000, sessionDownloadBytes: 240_000_000, sessionUploadBytes: 85_000_000),
            NetworkInterfaceDetail(name: "bridge0", displayName: "Thunderbolt Bridge", linkType: .thunderbolt, isUp: true, downloadBytesPerSec: 64_500_000, uploadBytesPerSec: 28_300_000, sessionDownloadBytes: 8_420_000_000, sessionUploadBytes: 3_110_000_000),
            NetworkInterfaceDetail(name: "utun4", displayName: "VPN Tunnel", linkType: .vpn, isUp: true, downloadBytesPerSec: 420_000, uploadBytesPerSec: 180_000, sessionDownloadBytes: 94_000_000, sessionUploadBytes: 41_000_000)
        ]

        let procs = [
            ProcessEntry(pid: 412, parentPID: 1, program: "WindowServer", command: "/System/Library/PrivateFrameworks/SkyLight.framework/WindowServer", threads: 28, user: "_windowserver", memoryMB: 648, cpuPercent: 11.4),
            ProcessEntry(pid: 1842, parentPID: 1, program: "OpsDeck", command: "/Applications/OpsDeck.app/Contents/MacOS/OpsDeck", threads: 14, user: "operator", memoryMB: 142, cpuPercent: 4.8),
            ProcessEntry(pid: 2104, parentPID: 1, program: "swift-frontend", command: "/Applications/Xcode.app/Contents/Developer/Toolchains/swift-frontend", threads: 8, user: "operator", memoryMB: 1120, cpuPercent: 9.2),
            ProcessEntry(pid: 892, parentPID: 1, program: "coreaudiod", command: "/usr/sbin/coreaudiod", threads: 11, user: "_coreaudiod", memoryMB: 64, cpuPercent: 1.9),
            ProcessEntry(pid: 3180, parentPID: 1842, program: "opsdeckctl", command: "/Applications/OpsDeck.app/Contents/MacOS/opsdeckctl serve", threads: 6, user: "operator", memoryMB: 38, cpuPercent: 0.7),
            ProcessEntry(pid: 512, parentPID: 1, program: "mds_stores", command: "/System/Library/Frameworks/CoreServices.framework/mds_stores", threads: 9, user: "root", memoryMB: 312, cpuPercent: 1.4),
            ProcessEntry(pid: 4410, parentPID: 1, program: "MetalCompiler", command: "/System/Library/Frameworks/Metal.framework/MTLCompilerService", threads: 4, user: "operator", memoryMB: 218, cpuPercent: 2.3),
            ProcessEntry(pid: 119, parentPID: 1, program: "logd", command: "/usr/libexec/logd", threads: 7, user: "root", memoryMB: 84, cpuPercent: 0.6)
        ]

        inspectorSnapshot = NodeDetailTelemetrySnapshot(
            protocolVersion: 2,
            nodeID: target.id,
            sampledAt: Date(),
            cpu: cpu,
            gpu: gpu,
            memory: memory,
            disks: disks,
            diskReadMBps: 54.7,
            diskWriteMBps: 23.2,
            networkInterfaces: nets,
            processes: procs,
            remoteProcessControlAllowed: isLocal
        )
        selectedNetworkInterface = nets.first?.name
        var cpuHist: [Double] = []
        var gpuHist: [Double] = []
        var dlHist: [Double] = []
        var ulHist: [Double] = []
        for i in 0..<48 {
            let x = Double(i)
            let cVal = cpu.totalPercent + sin(x * 0.28) * 11.0 + cos(x * 0.61) * 5.0
            let gVal = gpu.utilizationPercent + cos(x * 0.22) * 14.0 + sin(x * 0.5) * 4.0
            let dVal = 16.0 + sin(x * 0.35) * 8.5 + cos(x * 0.7) * 3.0
            let uVal = 5.8 + cos(x * 0.3) * 3.2
            cpuHist.append(max(6.0, min(92.0, cVal)))
            gpuHist.append(max(4.0, min(94.0, gVal)))
            dlHist.append(max(1.2, dVal))
            ulHist.append(max(0.4, uVal))
        }
        inspectorCPUHistory = cpuHist
        inspectorGPUHistory = gpuHist
        inspectorNetDLHistory = dlHist
        inspectorNetULHistory = ulHist
    }
}
