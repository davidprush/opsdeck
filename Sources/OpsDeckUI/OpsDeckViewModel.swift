import Foundation
import SwiftUI
import AppKit
import OpsDeckCore
import OpsDeckLink
import OpsDeckTelemetry
import OpsDeckRoles
import OpsDeckHealth
import OpsDeckAssistant

@Observable
@MainActor
public final class OpsDeckViewModel {
    public var activeTab: OpsDeckTab
    public var themeMode: OpsDeckThemeMode
    public var showHiveDeckTile: Bool

    public var nodes: [FleetNode] = []
    public var rolePlan: RolePlanSnapshot = RolePlanSnapshot()
    public var fleetEpoch: UInt64 = 1
    public var unenrolledIDs: Set<String> = []
    public var events: [FleetEvent] = []
    public var undoStack: [RoleUndoRecord] = []

    public var alerts: [FleetAlert] = []
    public var acknowledgedAlertIDs: Set<String> = []
    public var hiveDeckStatus: HiveDeckSwarmStatus = .unavailable
    public var discoveredPeers: [DiscoveredPeer] = []
    public var lastCheckAt: Date = Date()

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
    public let localNodeID: String
    public let localIdentity: NodeIdentity
    public var localPairingCode: String
    public var listeningPort: UInt16

    private let persistence: FleetPersistenceStore
    private let telemetryCollector = UserlandTelemetryCollector()
    public let assistant: AdvisoryCoordinator
    private var linkService: OpsDeckLinkService?
    private var probeTask: Task<Void, Never>?
    private var activityToken: NSObjectProtocol?

    public var palette: OpsDeckPalette {
        OpsDeckPalette.forMode(themeMode)
    }

    public var onlineCount: Int {
        nodes.filter(\.isOnline).count
    }

    /// Roles that only an unavailable Mac has. The Assistant uses the same rule.
    public var heldRoles: [HeldRoleItem] {
        rolePlan.heldOnlyOffline(in: nodes)
    }

    var heldRolesEvent: String {
        heldRoles.isEmpty ? "No held roles to plan" : "\(heldRoles.count) held \(heldRoles.count == 1 ? "role" : "roles") ready to plan"
    }

    public var canUndo: Bool {
        !undoStack.isEmpty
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
        HealthEvaluator.overallFleetBanner(nodes: nodes, rolePlan: rolePlan, alerts: alerts)
    }

    public init(
        useFixture: Bool = false,
        initialTab: OpsDeckTab = .fleet,
        initialTheme: OpsDeckThemeMode = .slate,
        stateDirectory: URL? = nil,
        preferredPort: UInt16 = OpsDeckConstants.defaultPort,
        assistant: AdvisoryCoordinator = AdvisoryCoordinator()
    ) {
        self.assistant = assistant
        self.isFixtureMode = useFixture
        self.activeTab = initialTab
        self.themeMode = initialTheme
        self.showHiveDeckTile = true
        self.persistence = FleetPersistenceStore(directoryURL: stateDirectory)
        let identity = persistence.loadOrCreateIdentity()
        self.localIdentity = identity
        self.localNodeID = identity.nodeID
        self.localPairingCode = PairingCodeAuth.generateSixDigitCode()
        self.listeningPort = preferredPort

        if useFixture {
            loadFixtureFleet()
        } else {
            loadLiveFleet(preferredPort: preferredPort)
        }

        recomputeDerivedState()
    }

    private func loadLiveFleet(preferredPort: UInt16) {
        let state = persistence.load()
        if let savedTheme = OpsDeckThemeMode(rawValue: state.themeModeRaw), activeTab == .fleet {
            self.themeMode = savedTheme
        }
        self.showHiveDeckTile = state.showHiveDeckTile
        self.fleetEpoch = max(1, state.fleetEpoch)
        self.unenrolledIDs = Set(state.unenrolledPeerIDs)
        self.unenrolledIDs.remove(localNodeID)

        let localInfo = LocalHostDetector.detect()
        let initialTelemetry = telemetryCollector.sample()
        let preferredLink = InterfaceClassifier.preferredLinkType()

        let localNode = FleetNode(
            id: localNodeID,
            displayName: localInfo.displayName,
            customLabel: state.localCustomLabel,
            chipName: localInfo.chipName,
            coreSummary: localInfo.coreSummary,
            hardwareSummary: localInfo.hardwareSummary,
            memoryTotalGB: localInfo.memoryTotalGB,
            hostAddress: "127.0.0.1",
            port: preferredPort,
            linkType: preferredLink,
            linkDetail: "Local node · \(preferredLink.badgeLabel)",
            linkRTTMs: 0,
            tlsFingerprint: localIdentity.tlsFingerprint,
            publicKeyBase64: localIdentity.publicKeyBase64,
            isLocal: true,
            reachability: .online,
            consecutiveMisses: 0,
            lastSeen: Date(),
            telemetry: initialTelemetry
        )

        var loadedNodes: [FleetNode] = [localNode]
        for peer in state.peers where peer.id != localNodeID && !unenrolledIDs.contains(peer.id) {
            loadedNodes.append(peer.toOfflineFleetNode())
        }
        self.nodes = loadedNodes

        let roles = state.roles.map(FleetRole.fromPersisted)
        self.rolePlan = RolePlanSnapshot(roles: roles, assignments: state.roleAssignments)
        self.hiveDeckStatus = HiveDeckStatusBridge.probe()

        appendEvent("OpsDeck started · \(loadedNodes.count) \(loadedNodes.count == 1 ? "Mac" : "Macs") in fleet", tone: .info)

        // Disable App Nap so background peer probes and listener stay responsive
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "OpsDeck fleet monitoring and pairing listener"
        )

        // Start link listener & Bonjour browser
        let service = OpsDeckLinkService(
            identity: localIdentity,
            localInfo: localInfo,
            preferredPort: preferredPort,
            fleetPSK: state.fleetPSK
        )
        self.localPairingCode = service.currentPairingCode()
        service.telemetryProvider = { [telemetryCollector] in
            telemetryCollector.sample()
        }
        service.rosterProvider = { [weak self] in
            guard let self else { return FleetRosterSnapshot(fleetEpoch: 1, members: []) }
            return MainActor.assumeIsolated {
                self.buildRosterSnapshot()
            }
        }
        service.onPeerPaired = { [weak self] outcome in
            Task { @MainActor [weak self] in
                self?.integratePairedPeer(outcome)
            }
        }
        service.onRosterReceived = { [weak self] env in
            Task { @MainActor [weak self] in
                self?.integrateRemoteRoster(env.payload)
            }
        }
        service.onPeerUnenrolled = { [weak self] peerID in
            Task { @MainActor [weak self] in
                self?.handleRemoteUnenroll(peerID: peerID)
            }
        }
        service.onDiscoveredPeersChanged = { [weak self] peers in
            Task { @MainActor [weak self] in
                self?.discoveredPeers = peers
            }
        }

        do {
            try service.start(enableBonjour: true)
            self.listeningPort = service.listeningPort
        } catch {
            appendEvent("Listener warning: \(error.localizedDescription)", tone: .warning)
        }
        self.linkService = service

        startProbeLoop()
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
        probeTask?.cancel()
        probeTask = nil
        assistant.stop()
        linkService?.stop()
        if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }
    }

    private func startProbeLoop() {
        probeTask?.cancel()
        probeTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(OpsDeckConstants.probeIntervalSeconds))
                guard !Task.isCancelled, let self else { break }
                await self.runTelemetryAndPeerProbeTick()
            }
        }
    }

    public func runTelemetryAndPeerProbeTick() async {
        guard !isFixtureMode else { return }
        let snap = telemetryCollector.sample()
        nodes = FleetRosterCoordinator.recordProbeSuccess(
            nodeID: localNodeID,
            telemetry: snap,
            rttMs: 0,
            in: nodes
        )

        let remotes = nodes.filter { !$0.isLocal }
        if let service = linkService {
            for peer in remotes {
                do {
                    let result = try await service.probePeerStatus(node: peer)
                    nodes = FleetRosterCoordinator.recordProbeSuccess(
                        nodeID: peer.id,
                        telemetry: result.telemetry,
                        rttMs: result.rttMs,
                        in: nodes
                    )
                    if let remoteRoster = result.roster?.payload {
                        integrateRemoteRoster(remoteRoster)
                    }
                } catch {
                    let wasOnline = peer.isOnline
                    nodes = FleetRosterCoordinator.recordProbeFailure(nodeID: peer.id, in: nodes)
                    if wasOnline, let updated = nodes.first(where: { $0.id == peer.id }), !updated.isOnline {
                        appendEvent("\(updated.effectiveName) unavailable · greyed", tone: .warning)
                    }
                }
            }
        }

        lastCheckAt = Date()
        recomputeDerivedState()
    }

    public func recomputeDerivedState() {
        self.alerts = HealthEvaluator.evaluateFleetAlerts(
            nodes: nodes,
            rolePlan: rolePlan,
            acknowledgedIDs: acknowledgedAlertIDs
        )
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
        let outcome = RolePlanner.apply(action, to: rolePlan, nodes: nodes)
        guard outcome.didChange else { return }
        rolePlan = outcome.snapshot
        if let undo = outcome.undoRecord {
            undoStack.append(undo)
        }
        fleetEpoch += 1
        appendEvent(outcome.eventMessage, tone: .success)
        persistAndBroadcast()
        recomputeDerivedState()
    }

    public func cancelPendingRoleAction() {
        pendingRoleAction = nil
    }

    public func defineRole(name: String, roleClass: RoleClass, notes: String = "") {
        let outcome = RolePlanner.defineRole(in: rolePlan, name: name, roleClass: roleClass, notes: notes)
        guard outcome.didChange else { return }
        rolePlan = outcome.snapshot
        if let undo = outcome.undoRecord {
            undoStack.append(undo)
        }
        fleetEpoch += 1
        appendEvent(outcome.eventMessage, tone: .success)
        persistAndBroadcast()
        recomputeDerivedState()
    }

    public func deleteRole(roleID: String) {
        let outcome = RolePlanner.deleteRole(in: rolePlan, roleID: roleID)
        guard outcome.didChange else { return }
        rolePlan = outcome.snapshot
        if let undo = outcome.undoRecord {
            undoStack.append(undo)
        }
        fleetEpoch += 1
        appendEvent(outcome.eventMessage, tone: .warning)
        persistAndBroadcast()
        recomputeDerivedState()
    }

    public func undoLastRoleChange() {
        guard let last = undoStack.popLast() else { return }
        rolePlan = RolePlanner.undo(last)
        fleetEpoch += 1
        appendEvent("Undid: \(last.summary)", tone: .info)
        persistAndBroadcast()
        recomputeDerivedState()
    }

    // MARK: - Fleet Membership & Labels

    public func renameNode(_ node: FleetNode, to newLabel: String) {
        let trimmed = newLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        nodes = nodes.map { n in
            guard n.id == node.id else { return n }
            var copy = n
            copy.customLabel = trimmed.isEmpty ? nil : trimmed
            return copy
        }
        fleetEpoch += 1
        appendEvent("Renamed \(node.displayName) → \(trimmed.isEmpty ? node.displayName : trimmed)", tone: .info)
        persistAndBroadcast()
        recomputeDerivedState()
    }

    public func confirmRemoveNode(_ node: FleetNode) {
        pendingRemoveNode = nil
        // Local node invariant: never remove this Mac's own local node
        guard !node.isLocal, node.id != localNodeID else {
            appendEvent("Cannot remove this Mac's own local node", tone: .warning)
            return
        }
        nodes.removeAll { $0.id == node.id }
        unenrolledIDs.insert(node.id)
        rolePlan = RolePlanner.removeNode(node.id, from: rolePlan)
        fleetEpoch += 1
        appendEvent("Removed \(node.effectiveName) from fleet", tone: .warning)
        persistAndBroadcast()
        if let service = linkService {
            Task { await service.notifyUnenroll(target: node) }
        }
        recomputeDerivedState()
    }

    public func confirmResetLocalFleet() {
        pendingResetConfirmation = false
        let remotes = nodes.filter { !$0.isLocal }
        if !isFixtureMode {
            _ = try? persistence.resetLocalFleet()
        }
        nodes = nodes.filter(\.isLocal)
        if var local = nodes.first {
            local.customLabel = nil
            nodes = [local]
        }
        rolePlan = RolePlanSnapshot()
        undoStack = []
        unenrolledIDs = []
        fleetEpoch = 1
        appendEvent("Local fleet reset (local Mac preserved)", tone: .warning)
        if let service = linkService {
            for peer in remotes {
                Task { await service.notifyUnenroll(target: peer) }
            }
        }
        recomputeDerivedState()
    }

    public func regeneratePairingCode() {
        if let service = linkService {
            localPairingCode = service.regeneratePairingCode()
        } else {
            localPairingCode = PairingCodeAuth.generateSixDigitCode()
        }
        appendEvent("Generated new 6-digit pairing code", tone: .info)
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
        guard let service = linkService else {
            pairErrorMessage = "Pairing is unavailable in static fixture mode."
            return
        }

        isPairingInFlight = true
        defer { isPairingInFlight = false }

        do {
            let outcome = try await service.pairWithPeer(
                host: host,
                port: port,
                code: code,
                expectedFingerprint: fp.isEmpty ? nil : fp
            )
            integratePairedPeer(outcome)
            pairCodeInput = ""
            pairFingerprintInput = ""
            showAddMacSheet = false
        } catch {
            // Keep host/port/code input so user can correct without retyping
            pairErrorMessage = error.localizedDescription
        }
    }

    public func integratePairedPeer(_ outcome: PairedPeerOutcome) {
        let peer = outcome.node
        guard peer.id != localNodeID else { return }
        unenrolledIDs.remove(peer.id)
        if let idx = nodes.firstIndex(where: { $0.id == peer.id }) {
            nodes[idx] = peer
        } else {
            nodes.append(peer)
        }
        if let service = linkService {
            service.fleetPSK = outcome.fleetPSK
        }
        fleetEpoch += 1
        appendEvent("\(peer.effectiveName) linked · 6-digit code", tone: .success)

        if let remoteRoster = outcome.verifiedRoster?.payload {
            integrateRemoteRoster(remoteRoster)
        }
        persistAndBroadcast()
        recomputeDerivedState()
    }

    public func integrateRemoteRoster(_ remote: FleetRosterSnapshot) {
        let result = FleetRosterCoordinator.merge(
            remote: remote,
            localNodeID: localNodeID,
            currentNodes: nodes,
            currentUnenrolled: unenrolledIDs,
            currentRolePlan: rolePlan,
            currentEpoch: fleetEpoch
        )
        nodes = result.nodes
        unenrolledIDs = result.unenrolledIDs
        rolePlan = result.rolePlan
        fleetEpoch = result.fleetEpoch

        for inherited in result.inheritedNodeIDs {
            let name = nodes.first(where: { $0.id == inherited })?.effectiveName ?? inherited
            appendEvent("Inherited fleet Mac: \(name)", tone: .info)
        }
        for removed in result.removedNodeIDs {
            appendEvent("Peer removed via fleet sync (\(removed.prefix(8)))", tone: .warning)
        }
        if result.didApplyRemotePlan {
            appendEvent("Synced shared role plan (epoch \(fleetEpoch))", tone: .info)
        }
        persistStateOnly()
        recomputeDerivedState()
    }

    public func handleRemoteUnenroll(peerID: String) {
        guard peerID != localNodeID else { return }
        guard let peer = nodes.first(where: { $0.id == peerID }) else { return }
        nodes.removeAll { $0.id == peerID }
        unenrolledIDs.insert(peerID)
        rolePlan = RolePlanner.removeNode(peerID, from: rolePlan)
        fleetEpoch += 1
        appendEvent("\(peer.effectiveName) unenrolled from fleet", tone: .warning)
        persistStateOnly()
        recomputeDerivedState()
    }

    // MARK: - Alerts & Optional HiveDeck Bridge

    public func acknowledgeAlert(_ alert: FleetAlert) {
        acknowledgedAlertIDs.insert(alert.id)
        recomputeDerivedState()
    }

    public func acknowledgeAllAlerts() {
        for a in alerts { acknowledgedAlertIDs.insert(a.id) }
        recomputeDerivedState()
    }

    public func openHiveDeck() {
        guard let url = hiveDeckStatus.appURL else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    public func setTheme(_ mode: OpsDeckThemeMode) {
        themeMode = mode
        persistStateOnly()
    }

    public func setShowHiveDeckTile(_ enabled: Bool) {
        showHiveDeckTile = enabled
        persistStateOnly()
    }

    // MARK: - Persistence & Broadcast

    public func buildRosterSnapshot() -> FleetRosterSnapshot {
        FleetRosterSnapshot(
            fleetEpoch: fleetEpoch,
            members: nodes.map(RosterMemberEntry.init),
            unenrolledIDs: Array(unenrolledIDs),
            rolePlan: rolePlan,
            updatedAt: Date()
        )
    }

    private func persistStateOnly() {
        guard !isFixtureMode else { return }
        var state = persistence.load()
        state.localCustomLabel = nodes.first(where: { $0.isLocal })?.customLabel
        state.fleetEpoch = fleetEpoch
        state.fleetPSK = linkService?.fleetPSK ?? state.fleetPSK
        state.peers = nodes.filter { !$0.isLocal }.map {
            PersistedPeerRecord(node: $0, fleetPSK: state.fleetPSK)
        }
        state.unenrolledPeerIDs = Array(unenrolledIDs)
        state.roles = rolePlan.roles.map { $0.toPersisted() }
        state.roleAssignments = rolePlan.assignments
        state.themeModeRaw = themeMode.rawValue
        state.showHiveDeckTile = showHiveDeckTile
        try? persistence.save(state)
    }

    private func persistAndBroadcast() {
        persistStateOnly()
        guard !isFixtureMode, let service = linkService else { return }
        let snapshot = buildRosterSnapshot()
        let onlineRemotes = nodes.filter { !$0.isLocal && $0.isOnline }
        for peer in onlineRemotes {
            Task { try? await service.syncRoster(snapshot, to: peer) }
        }
    }

    public func appendEvent(_ message: String, tone: EventTone) {
        events.insert(FleetEvent(message: message, tone: tone), at: 0)
        if events.count > 40 {
            events = Array(events.prefix(40))
        }
    }
}
