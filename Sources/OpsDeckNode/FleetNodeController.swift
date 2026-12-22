import Foundation
import Observation
import OpsDeckCore
import OpsDeckLink
import OpsDeckTelemetry
import OpsDeckRoles
import OpsDeckHealth

/// The fleet node: membership, role plan, health, pairing and saved state.
/// The windowed app and opsdeckctl both run this one, so they behave the same.
@Observable
@MainActor
public final class FleetNodeController {
    public var nodes: [FleetNode] = []
    public var rolePlan = RolePlanSnapshot()
    public var fleetEpoch: UInt64 = 1
    public var unenrolledIDs: Set<String> = []
    public var events: [FleetEvent] = []
    public var undoStack: [RoleUndoRecord] = []
    public private(set) var alerts: [FleetAlert] = []
    public var acknowledgedAlertIDs: Set<String> = []
    public private(set) var discoveredPeers: [DiscoveredPeer] = []
    public private(set) var lastCheckAt = Date()
    public private(set) var pairingCode: String
    public private(set) var listeningPort: UInt16

    public let localIdentity: NodeIdentity
    public var localNodeID: String { localIdentity.nodeID }
    public let store: FleetPersistenceStore

    /// Runs after every change of fleet, plan or alerts.
    @ObservationIgnored public var onStateChange: (() -> Void)?
    @ObservationIgnored public var onEvent: ((FleetEvent) -> Void)?
    /// The reason the last save failed, or nil.
    @ObservationIgnored public private(set) var saveError: String?

    /// False for the demo fleet, which never saves or links.
    private let isLive: Bool
    /// What runs this node: the OpsDeck app, or opsdeckctl serve.
    public let nodeKind: NodeKind
    @ObservationIgnored private let telemetryCollector = UserlandTelemetryCollector()
    @ObservationIgnored private let sharedRoster = SharedRoster()
    @ObservationIgnored private var removedByPeers: [String: PersistedPeerRecord] = [:]
    @ObservationIgnored private var pendingRelinkIDs: Set<String> = []
    @ObservationIgnored private var linkService: OpsDeckLinkService?
    @ObservationIgnored private var probeTask: Task<Void, Never>?
    @ObservationIgnored private var activityToken: NSObjectProtocol?

    private static let undoLimit = 40

    public init(
        stateDirectory: URL? = nil,
        preferredPort: UInt16 = OpsDeckConstants.defaultPort,
        isLive: Bool = true,
        nodeKind: NodeKind = .windowed
    ) {
        self.isLive = isLive
        self.nodeKind = nodeKind
        self.store = FleetPersistenceStore(directoryURL: stateDirectory)
        self.localIdentity = store.loadOrCreateIdentity()
        self.pairingCode = isLive ? store.loadOrCreatePairingCode() : PairingCodeAuth.generateSixDigitCode()
        self.listeningPort = preferredPort
        if isLive {
            loadSavedFleet()
        }
    }

    /// True while other Macs can reach this node.
    public var isListening: Bool { linkService?.isListening ?? false }
    public var canLink: Bool { linkService != nil }

    /// Roles that only an unavailable Mac has.
    public var heldRoles: [HeldRoleItem] { rolePlan.heldOnlyOffline(in: nodes) }

    public var fleetBanner: FleetBanner {
        HealthEvaluator.overallFleetBanner(nodes: nodes, rolePlan: rolePlan, alerts: alerts)
    }

    private func loadSavedFleet() {
        let state = store.load()
        fleetEpoch = max(1, state.fleetEpoch)
        unenrolledIDs = Set(state.unenrolledPeerIDs).subtracting([localNodeID])
        undoStack = (state.undo ?? []).map(RoleUndoRecord.fromPersisted)
        removedByPeers = Dictionary((state.removedByPeers ?? []).map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        pendingRelinkIDs = Set(state.pendingRelinkIDs ?? [])

        let info = LocalHostDetector.detect()
        let link = InterfaceClassifier.preferredLinkType()
        let localNode = FleetNode(
            id: localNodeID,
            displayName: info.displayName,
            customLabel: state.localCustomLabel,
            chipName: info.chipName,
            coreSummary: info.coreSummary,
            hardwareSummary: info.hardwareSummary,
            memoryTotalGB: info.memoryTotalGB,
            hostAddress: "127.0.0.1",
            port: listeningPort,
            linkType: link,
            linkDetail: "Local node · \(link.badgeLabel)",
            tlsFingerprint: localIdentity.tlsFingerprint,
            publicKeyBase64: localIdentity.publicKeyBase64,
            isLocal: true,
            telemetry: telemetryCollector.sample(),
            runsHeadless: nodeKind == .headless
        )
        nodes = [localNode] + state.peers
            .filter { $0.id != localNodeID && !unenrolledIDs.contains($0.id) }
            .map { $0.toOfflineFleetNode() }
        rolePlan = RolePlanSnapshot(roles: state.roles.map(FleetRole.fromPersisted), assignments: state.roleAssignments)
        recomputeDerivedState()
    }

    // MARK: - Running

    /// Starts the pairing listener, Bonjour and the peer checks.
    public func start(enableBonjour: Bool = true) throws {
        guard isLive else { return }
        appendEvent("OpsDeck started · \(nodes.count) \(nodes.count == 1 ? "Mac" : "Macs") in fleet", tone: .info)

        // Disable App Nap so background peer probes and listener stay responsive
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "OpsDeck fleet monitoring and pairing listener"
        )

        let service = OpsDeckLinkService(
            identity: localIdentity,
            preferredPort: listeningPort,
            fleetPSK: store.load().fleetPSK,
            pairingCode: pairingCode
        )
        // The link service calls the providers on its own threads, so they must not touch this main-actor object.
        service.nodeKind = nodeKind
        service.telemetryProvider = { [telemetryCollector] in telemetryCollector.sample() }
        service.rosterProvider = { [sharedRoster] in sharedRoster.value }
        service.onPeerPaired = { [weak self] outcome in
            Task { @MainActor [weak self] in self?.integratePairedPeer(outcome) }
        }
        service.onRosterReceived = { [weak self] env in
            Task { @MainActor [weak self] in
                // A Mac that was removed from this fleet has no say in it.
                guard let self, !self.unenrolledIDs.contains(env.signerNodeID) else { return }
                self.integrateRemoteRoster(env.payload)
            }
        }
        service.onStatusReceived = { [weak self] env in
            Task { @MainActor [weak self] in self?.handleStatus(env) }
        }
        service.onPeerKindReceived = { [weak self] peerID, kind in
            Task { @MainActor [weak self] in self?.recordReportedKind(kind, for: peerID) }
        }
        service.onPeerUnenrolled = { [weak self] peerID in
            Task { @MainActor [weak self] in self?.handleRemoteUnenroll(peerID: peerID) }
        }
        service.onRelinkRequested = { [weak self] env in
            await self?.handleRelinkRequest(env) ?? false
        }
        service.onDiscoveredPeersChanged = { [weak self] peers in
            Task { @MainActor [weak self] in self?.discoveredPeers = peers }
        }
        linkService = service
        startProbeLoop()
        try service.start(enableBonjour: enableBonjour)
    }

    public func stop() {
        probeTask?.cancel()
        probeTask = nil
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
                await self.checkFleet()
            }
        }
    }

    /// Samples this Mac and asks every linked Mac for its status.
    public func checkFleet() async {
        guard isLive else { return }
        nodes = FleetRosterCoordinator.recordProbeSuccess(
            nodeID: localNodeID,
            telemetry: telemetryCollector.sample(),
            rttMs: 0,
            in: nodes
        )
        if let service = linkService {
            for peer in nodes where !peer.isLocal {
                await check(peer, with: service)
            }
        }
        lastCheckAt = Date()
        recomputeDerivedState()
    }

    private func check(_ peer: FleetNode, with service: OpsDeckLinkService) async {
        do {
            let result = try await service.probePeerStatus(
                node: peer,
                localStatus: nodes.first(where: \.isLocal)?.telemetry
            )
            guard nodes.contains(where: { $0.id == peer.id }) else { return } // removed while it answered
            nodes = FleetRosterCoordinator.recordProbeSuccess(
                nodeID: peer.id,
                telemetry: result.telemetry,
                rttMs: result.rttMs,
                in: nodes
            )
            recordReportedKind(result.nodeKind, for: peer.id)
            if !peer.isOnline {
                appendEvent("\(peer.effectiveName) online", tone: .success)
            }
            if pendingRelinkIDs.contains(peer.id) {
                await relink(peer, with: service)
            }
            if let remoteRoster = result.roster?.payload {
                integrateRemoteRoster(remoteRoster)
            }
        } catch {
            nodes = FleetRosterCoordinator.recordProbeFailure(nodeID: peer.id, in: nodes)
            if peer.isOnline, let updated = nodes.first(where: { $0.id == peer.id }), !updated.isOnline {
                appendEvent("\(updated.effectiveName) unavailable · greyed", tone: .warning)
            }
        }
    }

    /// Remembers whether a linked Mac runs headless. A Mac that does not say keeps its last known state.
    private func recordReportedKind(_ kind: String?, for peerID: String) {
        guard let flag = FleetNode.headlessFlag(fromReported: kind),
              let idx = nodes.firstIndex(where: { $0.id == peerID && !$0.isLocal }),
              nodes[idx].runsHeadless != flag else { return }
        nodes[idx].runsHeadless = flag
        persist()
    }

    /// A linked Mac that reaches this one is online, also when macOS does not yet let this one reach out.
    private func handleStatus(_ env: SignedStatusEnvelope<NodeTelemetrySnapshot>) {
        guard let peer = nodes.first(where: {
            !$0.isLocal && $0.id == env.signerNodeID && $0.tlsFingerprint == env.tlsFingerprint
        }) else { return }
        nodes = FleetRosterCoordinator.recordProbeSuccess(
            nodeID: peer.id,
            telemetry: env.payload,
            rttMs: peer.linkRTTMs,
            in: nodes
        )
        if !peer.isOnline {
            appendEvent("\(peer.effectiveName) online", tone: .success)
        }
        recomputeDerivedState()
    }

    private func relink(_ peer: FleetNode, with service: OpsDeckLinkService) async {
        // A failed connection keeps the request for the next check.
        guard let accepted = try? await service.requestRelink(rosterSnapshot(), to: peer) else { return }
        pendingRelinkIDs.remove(peer.id)
        if accepted {
            appendEvent("\(peer.effectiveName) linked again", tone: .success)
        } else {
            appendEvent("\(peer.effectiveName) did not restore the link. Link it again with its pairing code.", tone: .warning)
        }
        persist()
    }

    public func recomputeDerivedState() {
        alerts = HealthEvaluator.evaluateFleetAlerts(
            nodes: nodes,
            rolePlan: rolePlan,
            acknowledgedIDs: acknowledgedAlertIDs
        )
        sharedRoster.value = rosterSnapshot()
        onStateChange?()
    }

    // MARK: - Role plan

    /// Applies one planned step. The outcome says what happened, also when nothing changed.
    @discardableResult
    public func applyRoleAction(_ action: RolePlanAction) -> RolePlanOutcome {
        commit(RolePlanner.apply(action, to: rolePlan, nodes: nodes), tone: .success)
    }

    @discardableResult
    public func defineRole(name: String, roleClass: RoleClass, notes: String = "") -> RolePlanOutcome {
        commit(RolePlanner.defineRole(in: rolePlan, name: name, roleClass: roleClass, notes: notes), tone: .success)
    }

    @discardableResult
    public func deleteRole(roleID: String) -> RolePlanOutcome {
        commit(RolePlanner.deleteRole(in: rolePlan, roleID: roleID), tone: .warning)
    }

    private func commit(_ outcome: RolePlanOutcome, tone: EventTone) -> RolePlanOutcome {
        guard outcome.didChange else { return outcome }
        rolePlan = outcome.snapshot
        if let undo = outcome.undoRecord {
            pushUndo(undo)
        }
        fleetEpoch += 1
        appendEvent(outcome.eventMessage, tone: tone)
        persistAndBroadcast()
        recomputeDerivedState()
        return outcome
    }

    private func pushUndo(_ record: RoleUndoRecord) {
        undoStack = (undoStack + [record]).suffix(Self.undoLimit)
    }

    /// Undoes the last role change or Mac removal and returns its summary.
    @discardableResult
    public func undoLastChange() -> String? {
        guard let last = undoStack.popLast() else { return nil }
        rolePlan = RolePlanner.undo(last)
        fleetEpoch += 1
        if let node = last.removedNode {
            unenrolledIDs.remove(node.id)
            if !nodes.contains(where: { $0.id == node.id }) {
                nodes.append(node)
            }
            pendingRelinkIDs.insert(node.id)
            // The removed Mac also counted up, so pass it. The higher epoch decides the merge.
            fleetEpoch += 1
        }
        appendEvent("Undid: \(last.summary)", tone: .info)
        persistAndBroadcast()
        recomputeDerivedState()
        return last.summary
    }

    // MARK: - Fleet membership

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

    /// Unlinks a Mac. Returns false for this Mac, which always stays.
    @discardableResult
    public func removeNode(_ node: FleetNode) -> Bool {
        guard !node.isLocal, node.id != localNodeID else {
            appendEvent("Cannot remove this Mac's own local node", tone: .warning)
            return false
        }
        var offline = node
        offline.reachability = .unavailable
        offline.consecutiveMisses = OpsDeckConstants.missThresholdForOffline
        let message = "Removed \(node.effectiveName) from fleet"
        pushUndo(RoleUndoRecord(
            summary: message,
            previousRoles: rolePlan.roles,
            previousAssignments: rolePlan.assignments,
            removedNode: offline
        ))
        dropNode(node.id)
        appendEvent(message, tone: .warning)
        persistAndBroadcast()
        if let service = linkService {
            Task { await service.notifyUnenroll(target: node) }
        }
        recomputeDerivedState()
        return true
    }

    private func dropNode(_ id: String) {
        nodes.removeAll { $0.id == id }
        unenrolledIDs.insert(id)
        pendingRelinkIDs.remove(id)
        rolePlan = RolePlanner.removeNode(id, from: rolePlan)
        fleetEpoch += 1
    }

    public func resetFleet() {
        let remotes = nodes.filter { !$0.isLocal }
        if isLive {
            _ = try? store.resetLocalFleet()
        }
        nodes = nodes.filter(\.isLocal).map { node in
            var copy = node
            copy.customLabel = nil
            return copy
        }
        rolePlan = RolePlanSnapshot()
        undoStack = []
        unenrolledIDs = []
        removedByPeers = [:]
        pendingRelinkIDs = []
        fleetEpoch = 1
        appendEvent("Local fleet reset (local Mac preserved)", tone: .warning)
        if let service = linkService {
            for peer in remotes {
                Task { await service.notifyUnenroll(target: peer) }
            }
        }
        recomputeDerivedState()
    }

    /// Makes a new pairing code and saves it. The old code stops working at once.
    @discardableResult
    public func rotatePairingCode() -> String {
        pairingCode = linkService?.regeneratePairingCode() ?? PairingCodeAuth.generateSixDigitCode()
        if isLive {
            save { $0.pairingCode = pairingCode }
        }
        appendEvent("Generated new 6-digit pairing code", tone: .info)
        return pairingCode
    }

    /// Links another Mac with the code that it shows.
    public func link(host: String, port: UInt16, code: String, expectedFingerprint: String?) async throws {
        guard let service = linkService else {
            throw OpsDeckPairingError.connectionFailed("This node is not running.")
        }
        integratePairedPeer(try await service.pairWithPeer(
            host: host,
            port: port,
            code: code,
            expectedFingerprint: expectedFingerprint
        ))
    }

    private func integratePairedPeer(_ outcome: PairedPeerOutcome) {
        var peer = outcome.node
        guard peer.id != localNodeID else { return }
        unenrolledIDs.remove(peer.id)
        removedByPeers[peer.id] = nil
        pendingRelinkIDs.remove(peer.id)
        if let idx = nodes.firstIndex(where: { $0.id == peer.id }) {
            peer.customLabel = nodes[idx].customLabel
            nodes[idx] = peer
        } else {
            nodes.append(peer)
        }
        linkService?.fleetPSK = outcome.fleetPSK
        fleetEpoch += 1
        appendEvent("\(peer.effectiveName) linked · 6-digit code", tone: .success)

        if let remoteRoster = outcome.verifiedRoster?.payload {
            integrateRemoteRoster(remoteRoster)
        }
        persistAndBroadcast()
        recomputeDerivedState()
    }

    private func integrateRemoteRoster(_ remote: FleetRosterSnapshot) {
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
        persist()
        recomputeDerivedState()
    }

    private func handleRemoteUnenroll(peerID: String) {
        guard let peer = nodes.first(where: { $0.id == peerID && !$0.isLocal }) else { return }
        removedByPeers[peerID] = PersistedPeerRecord(node: peer, fleetPSK: "")
        dropNode(peerID)
        appendEvent("\(peer.effectiveName) unenrolled from fleet", tone: .warning)
        persist()
        recomputeDerivedState()
    }

    /// Only the Mac that removed this one can restore the link, and only with the identity it was paired with.
    private func handleRelinkRequest(_ env: SignedStatusEnvelope<FleetRosterSnapshot>) -> Bool {
        if nodes.contains(where: { $0.id == env.signerNodeID && $0.tlsFingerprint == env.tlsFingerprint }) {
            return true // it never heard of the removal
        }
        guard let record = removedByPeers[env.signerNodeID], record.tlsFingerprint == env.tlsFingerprint else {
            return false
        }
        removedByPeers[record.id] = nil
        unenrolledIDs.remove(record.id)
        nodes.append(record.toOfflineFleetNode())
        appendEvent("\(nodes[nodes.count - 1].effectiveName) linked again", tone: .success)
        integrateRemoteRoster(env.payload)
        return true
    }

    // MARK: - Alerts and events

    public func acknowledgeAlerts(_ ids: [String]) {
        acknowledgedAlertIDs.formUnion(ids)
        recomputeDerivedState()
    }

    public func appendEvent(_ message: String, tone: EventTone) {
        let event = FleetEvent(message: message, tone: tone)
        events = Array(([event] + events).prefix(40))
        onEvent?(event)
    }

    // MARK: - Saved state and sync

    public func rosterSnapshot() -> FleetRosterSnapshot {
        FleetRosterSnapshot(
            fleetEpoch: fleetEpoch,
            members: nodes.map(RosterMemberEntry.init),
            unenrolledIDs: Array(unenrolledIDs),
            rolePlan: rolePlan
        )
    }

    /// Changes fields that the node does not manage, such as the theme.
    public func save(_ change: (inout PersistedFleetState) -> Void) {
        guard isLive else { return }
        var state = store.load()
        change(&state)
        do {
            try store.save(state)
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func persist() {
        save { state in
            state.localCustomLabel = nodes.first(where: \.isLocal)?.customLabel
            state.fleetEpoch = fleetEpoch
            state.fleetPSK = linkService?.fleetPSK ?? state.fleetPSK
            let psk = state.fleetPSK
            state.peers = nodes.filter { !$0.isLocal }.map { PersistedPeerRecord(node: $0, fleetPSK: psk) }
            state.unenrolledPeerIDs = Array(unenrolledIDs)
            state.roles = rolePlan.roles.map { $0.toPersisted() }
            state.roleAssignments = rolePlan.assignments
            state.undo = undoStack.map { $0.toPersisted() }
            state.removedByPeers = Array(removedByPeers.values)
            state.pendingRelinkIDs = Array(pendingRelinkIDs)
        }
    }

    private func persistAndBroadcast() {
        persist()
        guard let service = linkService else { return }
        let snapshot = rosterSnapshot()
        for peer in nodes where !peer.isLocal && peer.isOnline {
            Task { try? await service.syncRoster(snapshot, to: peer) }
        }
    }
}

/// The current roster, readable from the link service's threads.
private final class SharedRoster: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = FleetRosterSnapshot(fleetEpoch: 1, members: [])

    var value: FleetRosterSnapshot {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
