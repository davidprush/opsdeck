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
    public var pendingRoleAction: RolePlanAction? = nil
    public var pendingRemoveNode: FleetNode? = nil
    public var pendingResetConfirmation: Bool = false
    public var renamingNode: FleetNode? = nil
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
        claim: NodeClaim? = nil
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
            startLiveFleet(claim: claim)
        }

        node.onStateChange = { [weak self] in self?.updateAssistant() }
        node.recomputeDerivedState()
    }

    private func startLiveFleet(claim: NodeClaim?) {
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

        do {
            try node.start()
            if let claim {
                controlServer = try ControlServer(node: node, kind: .windowed, claim: claim)
            }
        } catch {
            node.appendEvent("Listener warning: \(error.localizedDescription)", tone: .warning)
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
            linkType: .thunderbolt,
            linkDetail: "TB to Mac Studio",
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
}
