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
    @ObservationIgnored public let detailCollector = DetailTelemetryCollector()
    public private(set) var allowRemoteProcessControl: Bool = false
    @ObservationIgnored private let sharedRemoteProcessControl = SharedBool(false)
    @ObservationIgnored private var seenProcessActionNonces: Set<String> = []
    @ObservationIgnored private let sharedRoster = SharedRoster()
    @ObservationIgnored private var removedByPeers: [String: PersistedPeerRecord] = [:]
    @ObservationIgnored private var pendingRelinkIDs: Set<String> = []
    /// Macs that joined by pairing, mapped to the Macs already linked here when they joined.
    @ObservationIgnored private var pairedProtectedIDs: [String: Set<String>] = [:]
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
        pairedProtectedIDs = (state.pairedProtectedIDs ?? [:]).mapValues(Set.init)
        allowRemoteProcessControl = state.allowRemoteProcessControl ?? false
        sharedRemoteProcessControl.value = allowRemoteProcessControl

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
            runsHeadless: nodeKind == .headless,
            kindVerified: true
        )
        nodes = [localNode] + state.peers
            .filter { $0.id != localNodeID && !unenrolledIDs.contains($0.id) }
            .map { $0.toCheckingFleetNode() }
        rolePlan = RolePlanSnapshot(roles: state.roles.map(FleetRole.fromPersisted), assignments: state.roleAssignments)
        applyPrivateAddressBook()
        migrateReportedNamesAtLaunch()
        recomputeDerivedState()
    }

    /// Applies optional user address lists from fleet-addresses.json beside the saved fleet state.
    /// That file is local and untracked. Keys are node IDs.
    private func applyPrivateAddressBook() {
        guard let book = PrivateFleetAddressBook.load(from: store.directoryURL) else { return }
        for (peerID, addresses) in book.peers {
            let ordered = PeerAddressing.orderedUnique(addresses)
            guard let first = ordered.first,
                  let idx = nodes.firstIndex(where: { $0.id == peerID && !$0.isLocal }) else { continue }
            nodes[idx].hostAddress = first
            nodes[idx].alternateAddresses = Array(ordered.dropFirst())
            nodes[idx].addressOrderLocked = true
        }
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
        service.detailTelemetryProvider = { [detailCollector, localNodeID, sharedRemoteProcessControl] in
            detailCollector.sample(nodeID: localNodeID, remoteProcessControlAllowed: sharedRemoteProcessControl.value)
        }
        service.onProcessActionRequested = { [weak self] env in
            await self?.handleRemoteProcessAction(env) ?? ProcessActionResponse(pid: env.payload.pid, accepted: false, reason: "Node unavailable.")
        }
        service.rosterProvider = { [sharedRoster] in sharedRoster.value }
        service.knownPeerPublicKeysProvider = { [sharedRoster, localNodeID] in
            Set(sharedRoster.value.members.compactMap { member in
                guard member.nodeID != localNodeID, !member.publicKeyBase64.isEmpty else { return nil }
                return member.publicKeyBase64
            })
        }
        service.onPeerPaired = { [weak self] outcome in
            Task { @MainActor [weak self] in self?.integratePairedPeer(outcome) }
        }
        service.onRosterReceived = { [weak self] env in
            Task { @MainActor [weak self] in
                // A Mac that was removed from this fleet has no say in it.
                guard let self, !self.unenrolledIDs.contains(env.signerNodeID),
                      self.isFromLinkedMac(signerNodeID: env.signerNodeID, fingerprint: env.tlsFingerprint,
                                           publicKey: env.signerPublicKeyBase64) else { return }
                self.integrateRemoteRoster(env.payload, from: env.signerNodeID)
            }
        }
        service.onStatusReceived = { [weak self] env in
            Task { @MainActor [weak self] in self?.handleStatus(env) }
        }
        service.onPeerKindReceived = { [weak self] claimedID, statement in
            Task { @MainActor [weak self] in self?.recordIncomingKind(statement, claimedID: claimedID) }
        }
        service.onPeerUnenrolled = { [weak self] signed in
            Task { @MainActor [weak self] in self?.handleRemoteUnenroll(signed: signed) }
        }
        service.onRelinkRequested = { [weak self] env in
            await self?.handleRelinkRequest(env) ?? false
        }
        service.onDiscoveredPeersChanged = { [weak self] peers in
            Task { @MainActor [weak self] in
                self?.discoveredPeers = peers
                self?.refreshNamesFromBonjour()
            }
        }
        linkService = service
        try service.start(enableBonjour: enableBonjour)
        startProbeLoop()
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
                guard !Task.isCancelled, let self else { break }
                await self.checkFleet()
                try? await Task.sleep(for: .seconds(OpsDeckConstants.probeIntervalSeconds))
            }
        }
    }

    public func setAllowRemoteProcessControl(_ allowed: Bool) {
        allowRemoteProcessControl = allowed
        sharedRemoteProcessControl.value = allowed
        save { $0.allowRemoteProcessControl = allowed }
        appendEvent(allowed ? "Remote process control opted in" : "Remote process control set to read-only", tone: .info)
    }

    /// Protocol v2: On-demand detailed telemetry for an open System Inspector.
    public func requestDetailTelemetry(for nodeID: String) async -> DetailTelemetryFetchResult {
        if nodeID == localNodeID {
            let snap = detailCollector.sample(nodeID: localNodeID, remoteProcessControlAllowed: allowRemoteProcessControl)
            return .snapshot(snap)
        }
        guard let peer = nodes.first(where: { $0.id == nodeID && !$0.isLocal }) else {
            return .unavailable("Mac is no longer in the fleet.")
        }
        guard peer.isOnline || peer.isChecking else {
            return .unavailable("\(peer.effectiveName) is currently unavailable.")
        }
        guard let service = linkService else {
            return .unavailable("Link service is not active.")
        }
        let result = await service.requestDetailTelemetry(from: peer)
        if case .snapshot = result, let sticky = service.stickyEndpoint(for: peer.id) {
            promoteWorkingEndpoint(host: sticky.host, port: sticky.port, for: peer.id)
        }
        return result
    }

    /// Protocol v2: Perform a Terminate/Kill action locally, or remotely only when peer opted in.
    public func performProcessAction(
        pid: Int32,
        signal: ProcessSignal,
        on nodeID: String
    ) async -> ProcessActionResponse {
        if nodeID == localNodeID {
            return executeLocalProcessSignal(pid: pid, signal: signal)
        }
        guard let peer = nodes.first(where: { $0.id == nodeID && !$0.isLocal }) else {
            return ProcessActionResponse(pid: pid, accepted: false, reason: "Target Mac not found.")
        }
        guard let service = linkService else {
            return ProcessActionResponse(pid: pid, accepted: false, reason: "Link service is not active.")
        }
        do {
            return try await service.sendProcessAction(ProcessActionRequest(pid: pid, signal: signal), to: peer)
        } catch {
            return ProcessActionResponse(pid: pid, accepted: false, reason: error.localizedDescription)
        }
    }

    /// Enforces the approved Remote Process Policy on incoming signed process action requests.
    public func handleRemoteProcessAction(_ env: SignedStatusEnvelope<ProcessActionRequest>) -> ProcessActionResponse {
        let req = env.payload
        guard allowRemoteProcessControl else {
            return ProcessActionResponse(pid: req.pid, accepted: false, reason: "Read-only on remote Mac (remote process control is disabled).")
        }
        guard !unenrolledIDs.contains(env.signerNodeID),
              isFromLinkedMac(signerNodeID: env.signerNodeID, fingerprint: env.tlsFingerprint, publicKey: env.signerPublicKeyBase64) else {
            return ProcessActionResponse(pid: req.pid, accepted: false, reason: "Sender is not an authorized linked Mac.")
        }
        guard !req.nonce.isEmpty, !seenProcessActionNonces.contains(req.nonce) else {
            return ProcessActionResponse(pid: req.pid, accepted: false, reason: "Duplicate or missing process action nonce.")
        }
        guard abs(Date().timeIntervalSince(req.timestamp)) <= 120 else {
            return ProcessActionResponse(pid: req.pid, accepted: false, reason: "Process action request expired.")
        }
        seenProcessActionNonces.insert(req.nonce)
        return executeLocalProcessSignal(pid: req.pid, signal: req.signal)
    }

    public func executeLocalProcessSignal(pid: Int32, signal: ProcessSignal) -> ProcessActionResponse {
        guard pid > 1 else {
            return ProcessActionResponse(pid: pid, accepted: false, reason: "Refusing to signal system PID \(pid).")
        }
        guard pid != getpid() else {
            return ProcessActionResponse(pid: pid, accepted: false, reason: "Refusing to terminate OpsDeck itself.")
        }
        if kill(pid, signal.posixSignal) == 0 {
            appendEvent("Sent \(signal.label) to PID \(pid)", tone: .warning)
            return ProcessActionResponse(pid: pid, accepted: true, reason: nil)
        }
        let msg = String(cString: strerror(errno))
        return ProcessActionResponse(pid: pid, accepted: false, reason: "Signal failed: \(msg)")
    }

    /// Samples this Mac and asks every linked Mac for its status concurrently.
    public func checkFleet() async {
        guard isLive else { return }
        let localSample = telemetryCollector.sample()
        nodes = FleetRosterCoordinator.recordProbeSuccess(
            nodeID: localNodeID,
            telemetry: localSample,
            rttMs: 0,
            in: nodes
        )
        if let service = linkService {
            let peers = nodes.filter { !$0.isLocal }
            await withTaskGroup(of: (FleetNode, Result<(telemetry: NodeTelemetrySnapshot, rttMs: Double, roster: SignedStatusEnvelope<FleetRosterSnapshot>?, verifiedHeadless: Bool?, linkType: LinkType, resolvedHost: String, resolvedPort: UInt16, reportedName: String, reportedNodeID: String, reportedPublicKey: String, reportedFingerprint: String, advertisedAddresses: [String]), Error>).self) { group in
                for peer in peers {
                    group.addTask {
                        do {
                            let res = try await service.probePeerStatus(node: peer, localStatus: localSample)
                            return (peer, .success(res))
                        } catch {
                            return (peer, .failure(error))
                        }
                    }
                }
                for await (peer, outcome) in group {
                    await applyProbeOutcome(outcome, for: peer, service: service)
                }
            }
        }
        lastCheckAt = Date()
        recomputeDerivedState()
    }

    private func applyProbeOutcome(
        _ outcome: Result<(telemetry: NodeTelemetrySnapshot, rttMs: Double, roster: SignedStatusEnvelope<FleetRosterSnapshot>?, verifiedHeadless: Bool?, linkType: LinkType, resolvedHost: String, resolvedPort: UInt16, reportedName: String, reportedNodeID: String, reportedPublicKey: String, reportedFingerprint: String, advertisedAddresses: [String]), Error>,
        for peer: FleetNode,
        service: OpsDeckLinkService
    ) async {
        switch outcome {
        case .success(let result):
            guard nodes.contains(where: { $0.id == peer.id }) else { return } // removed while it answered
            nodes = FleetRosterCoordinator.recordProbeSuccess(
                nodeID: peer.id,
                telemetry: result.telemetry,
                rttMs: result.rttMs,
                in: nodes
            )
            promoteWorkingEndpoint(host: result.resolvedHost, port: result.resolvedPort, for: peer.id)
            recordVerifiedKind(result.verifiedHeadless, for: peer.id)
            if let idx = nodes.firstIndex(where: { $0.id == peer.id }), result.linkType != .unknown {
                nodes[idx].linkType = result.linkType
                if PeerAddressing.isTailscaleAddress(result.resolvedHost) {
                    nodes[idx].linkDetail = "via Tailscale"
                } else {
                    nodes[idx].linkDetail = "via \(result.linkType.badgeLabel)"
                }
            }
            if !peer.isOnline {
                appendEvent("\(peer.effectiveName) online", tone: .success)
            }
            if pendingRelinkIDs.contains(peer.id) {
                await relink(peer, with: service)
            }
            applyReportedPeerName(
                result.reportedName,
                to: peer.id,
                reportedNodeID: result.reportedNodeID,
                reportedPublicKey: result.reportedPublicKey,
                reportedFingerprint: result.reportedFingerprint
            )
            rememberAdvertisedTailscaleAddresses(result.advertisedAddresses, for: peer.id)
            if let remoteRoster = result.roster?.payload {
                integrateRemoteRoster(remoteRoster, from: peer.id)
            }
            recomputeDerivedState()
        case .failure:
            nodes = FleetRosterCoordinator.recordProbeFailure(nodeID: peer.id, in: nodes)
            if let idx = nodes.firstIndex(where: { $0.id == peer.id && !$0.isLocal }),
               nodes[idx].reachability == .unavailable {
                nodes[idx].linkDetail = unreachableReason(for: nodes[idx], service: service)
            }
            if peer.isOnline, let updated = nodes.first(where: { $0.id == peer.id }), !updated.isOnline {
                appendEvent("\(updated.effectiveName) unavailable · greyed", tone: .warning)
            }
            recomputeDerivedState()
        }
    }

    private func promoteWorkingEndpoint(host: String, port: UInt16, for peerID: String) {
        guard let idx = nodes.firstIndex(where: { $0.id == peerID && !$0.isLocal }) else { return }
        // A user-configured order stays as saved. The working endpoint is remembered only as the sticky runtime choice.
        if nodes[idx].addressOrderLocked == true { return }
        let oldHost = nodes[idx].hostAddress
        let oldPort = nodes[idx].port
        guard oldHost != host || oldPort != port else { return }
        var alts = nodes[idx].alternateAddresses.filter { $0 != host }
        if !oldHost.isEmpty, !InterfaceClassifier.isLoopbackAddress(oldHost), !alts.contains(oldHost) {
            alts.insert(oldHost, at: 0)
        }
        if alts.count > 12 {
            let tail = alts.filter { PeerAddressing.isTailscaleAddress($0) }
            var kept = Array(alts.prefix(12))
            for address in tail where !kept.contains(address) {
                if let drop = kept.lastIndex(where: { !PeerAddressing.isTailscaleAddress($0) }) {
                    kept[drop] = address
                }
            }
            alts = kept
        }
        nodes[idx].hostAddress = host
        nodes[idx].port = port
        nodes[idx].alternateAddresses = alts
        persist()
    }

    /// A linked Mac sent its status and kind statement to this one.
    /// The kind counts only when the statement is signed by the identity stored for the already linked Mac with that ID.
    /// An unknown or unlinked identity, or a statement signed by any other identity, changes nothing.
    private func recordIncomingKind(_ statement: SignedStatusEnvelope<NodeKindStatement>?, claimedID: String) {
        guard let peer = nodes.first(where: { !$0.isLocal && $0.id == claimedID }),
              !peer.tlsFingerprint.isEmpty,
              !peer.publicKeyBase64.isEmpty, statement?.signerPublicKeyBase64 == peer.publicKeyBase64 else { return }
        let verified = FleetNode.verifiedHeadless(from: statement, peerID: peer.id, fingerprint: peer.tlsFingerprint)
        recordVerifiedKind(verified, for: peer.id)
    }

    /// Remembers a linked Mac's kind only when its own signed statement confirmed it.
    /// A missing or invalid statement changes nothing: an earlier verified kind stays, and a Mac never verified stays unknown.
    private func recordVerifiedKind(_ verified: Bool?, for peerID: String) {
        guard let flag = verified,
              let idx = nodes.firstIndex(where: { $0.id == peerID && !$0.isLocal }),
              nodes[idx].runsHeadless != flag || nodes[idx].kindVerified != true else { return }
        nodes[idx].runsHeadless = flag
        nodes[idx].kindVerified = true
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
            removedByPeers[node.id] = nil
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
        removedByPeers[node.id] = nil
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
        pairedProtectedIDs = [:]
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
    /// host may be one address or an ordered list separated by commas, semicolons, or newlines.
    public func link(host: String, port: UInt16, code: String, expectedFingerprint: String?) async throws {
        guard let service = linkService else {
            throw OpsDeckPairingError.connectionFailed("This node is not running.")
        }
        let ordered = PeerAddressing.orderedUnique(PeerAddressing.parseOrderedList(host))
        guard let first = ordered.first else {
            throw OpsDeckPairingError.invalidHostOrPort
        }
        var lastError: Error = OpsDeckPairingError.timeout
        var outcome: PairedPeerOutcome?
        var reached: String?
        for candidate in ordered {
            do {
                outcome = try await service.pairWithPeer(
                    host: candidate,
                    port: port,
                    code: code,
                    expectedFingerprint: expectedFingerprint
                )
                reached = candidate
                break
            } catch {
                lastError = error
            }
        }
        guard let paired = outcome, let reached else { throw lastError }
        var adjusted = paired
        if ordered.count > 1 {
            adjusted = PairedPeerOutcome(
                node: {
                    var node = paired.node
                    node.hostAddress = ordered[0]
                    node.alternateAddresses = Array(ordered.dropFirst())
                    node.addressOrderLocked = true
                    return node
                }(),
                reportedNodeKind: paired.reportedNodeKind,
                verifiedStatus: paired.verifiedStatus,
                verifiedRoster: paired.verifiedRoster,
                fleetPSK: paired.fleetPSK
            )
            if reached.caseInsensitiveCompare(ordered[0]) != .orderedSame {
                service.rememberStickyEndpoint(nodeID: paired.node.id, host: reached, port: port)
            }
        }
        integratePairedPeer(adjusted)
    }

    /// Replaces a peer's ordered address list and locks that order.
    public func setOrderedAddresses(_ addresses: [String], for peerID: String) {
        let ordered = PeerAddressing.orderedUnique(addresses)
        guard let first = ordered.first,
              let idx = nodes.firstIndex(where: { $0.id == peerID && !$0.isLocal }) else { return }
        nodes[idx].hostAddress = first
        nodes[idx].alternateAddresses = Array(ordered.dropFirst())
        nodes[idx].addressOrderLocked = true
        persist()
        recomputeDerivedState()
    }

    public func orderedAddresses(for peerID: String) -> [String] {
        guard let peer = nodes.first(where: { $0.id == peerID }) else { return [] }
        return PeerAddressing.orderedUnique([peer.hostAddress] + peer.alternateAddresses)
    }

    private func integratePairedPeer(_ outcome: PairedPeerOutcome) {
        var peer = outcome.node
        guard peer.id != localNodeID else { return }
        // An already linked Mac keeps its stored identity. A pairing that claims its ID with another key changes nothing.
        guard !peer.publicKeyBase64.isEmpty else {
            appendEvent("Pairing refused: \(peer.effectiveName) sent no public key", tone: .warning)
            return
        }
        if let existing = nodes.first(where: { $0.id == peer.id && !$0.isLocal }),
           existing.tlsFingerprint != peer.tlsFingerprint
            || (!existing.publicKeyBase64.isEmpty && existing.publicKeyBase64 != peer.publicKeyBase64) {
            appendEvent("Pairing refused: \(existing.effectiveName) is already linked with a different identity", tone: .warning)
            return
        }
        unenrolledIDs.remove(peer.id)
        removedByPeers[peer.id] = nil
        pendingRelinkIDs.remove(peer.id)
        // A Mac that joins by pairing is remembered with the Macs already linked here, this one included.
        // If it is linked here already, it keeps what was remembered when it first joined.
        let alreadyLinked = nodes.contains { $0.id == peer.id && !$0.isLocal }
        if !alreadyLinked {
            pairedProtectedIDs[peer.id] = Set(nodes.map(\.id)).union([localNodeID])
        }
        if let idx = nodes.firstIndex(where: { $0.id == peer.id }) {
            peer.customLabel = nodes[idx].customLabel
            // Re-pairing with a single address must not erase a user-configured ordered list.
            if nodes[idx].addressOrderLocked == true, peer.addressOrderLocked != true {
                peer.hostAddress = nodes[idx].hostAddress
                peer.alternateAddresses = nodes[idx].alternateAddresses
                peer.addressOrderLocked = true
                peer.nameAliases = nodes[idx].nameAliases
            }
            // A linked Mac whose stored public key is empty keeps its identity; fill the key only from the proven pairing.
            nodes[idx] = peer
        } else {
            nodes.append(peer)
        }
        linkService?.fleetPSK = outcome.fleetPSK
        fleetEpoch += 1
        appendEvent("\(peer.effectiveName) linked · 6-digit code", tone: .success)

        // A roster received during pairing may only add Macs.
        if let remoteRoster = outcome.verifiedRoster?.payload {
            integrateRemoteRoster(remoteRoster, additionsOnly: true)
        }
        persistAndBroadcast()
        recomputeDerivedState()
    }

    /// from: the linked Mac that signed this roster, when known.
    private func integrateRemoteRoster(_ remote: FleetRosterSnapshot, from signerID: String? = nil, additionsOnly: Bool = false) {
        // A roster from a Mac that was not linked here before it arrived may only add Macs.
        let senderNotLinked = signerID.map { id in !nodes.contains { !$0.isLocal && $0.id == id } } ?? false
        let onlyAdditions = additionsOnly || senderNotLinked
        // A later roster from a Mac that joined by pairing cannot remove, rename or restore the Macs that were
        // already linked here when it joined, and cannot change the roles those Macs hold.
        let protected = onlyAdditions ? [] : (signerID.flatMap { pairedProtectedIDs[$0] } ?? [])
        // The Macs linked here before this roster is applied, this one included.
        let linkedBefore = Set(nodes.map(\.id)).union([localNodeID])
        let unenrolledBefore = unenrolledIDs
        let result = FleetRosterCoordinator.merge(
            remote: remote,
            localNodeID: localNodeID,
            currentNodes: nodes,
            currentUnenrolled: unenrolledIDs,
            currentRolePlan: rolePlan,
            currentEpoch: fleetEpoch,
            additionsOnly: onlyAdditions,
            protectedIDs: protected
        )
        nodes = result.nodes
        unenrolledIDs = result.unenrolledIDs
        rolePlan = result.rolePlan
        fleetEpoch = result.fleetEpoch
        // A Mac that is linked again, or that this fleet dropped, no longer has a removal to undo.
        for linked in nodes where !linked.isLocal { removedByPeers[linked.id] = nil }
        for removed in result.removedNodeIDs { removedByPeers[removed] = nil }

        for inherited in result.inheritedNodeIDs {
            let name = nodes.first(where: { $0.id == inherited })?.effectiveName ?? inherited
            appendEvent("Inherited fleet Mac: \(name)", tone: .info)
            // A Mac first learned here through fleet sync is remembered with the Macs already linked here at that
            // moment. Its later rosters cannot remove, rename or restore those Macs, or change the roles they hold.
            // A Mac that was removed and is restored is not newly learned, and a Mac that already has a remembered
            // set, such as one that joined by pairing, keeps it.
            if inherited != localNodeID, !unenrolledBefore.contains(inherited), pairedProtectedIDs[inherited] == nil {
                pairedProtectedIDs[inherited] = linkedBefore.subtracting([inherited])
            }
        }
        for removed in result.removedNodeIDs {
            appendEvent("Peer removed via fleet sync (\(removed.prefix(8)))", tone: .warning)
        }
        if result.didApplyRemotePlan {
            appendEvent("Synced shared role plan (epoch \(fleetEpoch))", tone: .info)
        }
        // The signer reporting its own roster name refreshes that Mac even when roster rules block third-party renames.
        if let signerID, let own = remote.members.first(where: { $0.nodeID == signerID }),
           let peer = nodes.first(where: { $0.id == signerID && !$0.isLocal }) {
            applyReportedPeerName(
                own.displayName,
                to: signerID,
                reportedNodeID: signerID,
                reportedPublicKey: peer.publicKeyBase64,
                reportedFingerprint: peer.tlsFingerprint
            )
        }
        persist()
        recomputeDerivedState()
    }

    /// True when the signer is an already linked Mac and the signature's identity is the one stored for it.
    private func isFromLinkedMac(signerNodeID: String, fingerprint: String, publicKey: String) -> Bool {
        guard let peer = nodes.first(where: { !$0.isLocal && $0.id == signerNodeID }),
              !peer.tlsFingerprint.isEmpty, peer.tlsFingerprint == fingerprint else { return false }
        return !peer.publicKeyBase64.isEmpty && peer.publicKeyBase64 == publicKey
    }

    private func handleRemoteUnenroll(signed: SignedStatusEnvelope<UnenrollStatement>) {
        let peerID = signed.signerNodeID
        guard signed.verify(),
              isFromLinkedMac(signerNodeID: peerID, fingerprint: signed.tlsFingerprint, publicKey: signed.signerPublicKeyBase64) else { return }
        handleRemoteUnenroll(peerID: peerID)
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
    private func handleRelinkRequest(_ env: SignedStatusEnvelope<RelinkStatement>) -> Bool {
        if nodes.contains(where: { $0.id == env.signerNodeID && $0.tlsFingerprint == env.tlsFingerprint }) {
            removedByPeers[env.signerNodeID] = nil
            return true // it never heard of the removal
        }
        guard let record = removedByPeers[env.signerNodeID], record.tlsFingerprint == env.tlsFingerprint,
              record.publicKeyBase64.isEmpty || record.publicKeyBase64 == env.signerPublicKeyBase64 else {
            return false
        }
        removedByPeers[record.id] = nil
        unenrolledIDs.remove(record.id)
        nodes.append(record.toOfflineFleetNode())
        appendEvent("\(nodes[nodes.count - 1].effectiveName) linked again", tone: .success)
        persist()
        recomputeDerivedState()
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
        let advertised = LocalTailscaleAdvertisement.addresses()
        let members = nodes.map { node -> RosterMemberEntry in
            var entry = RosterMemberEntry(node: node)
            guard node.isLocal, !advertised.isEmpty else { return entry }
            var alts = entry.alternateAddresses ?? []
            for address in advertised where address.caseInsensitiveCompare(entry.hostAddress) != .orderedSame
                && !alts.contains(where: { $0.caseInsensitiveCompare(address) == .orderedSame }) {
                alts.append(address)
            }
            entry.alternateAddresses = alts
            return entry
        }
        return FleetRosterSnapshot(
            fleetEpoch: fleetEpoch,
            members: members,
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



    /// Stores Tailscale addresses a peer advertised for itself, so later probes can fall back to them.
    func rememberAdvertisedTailscaleAddresses(_ addresses: [String], for peerID: String) {
        guard let idx = nodes.firstIndex(where: { $0.id == peerID && !$0.isLocal }) else { return }
        var alts = nodes[idx].alternateAddresses
        var changed = false
        for raw in addresses {
            let address = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !address.isEmpty, PeerAddressing.isTailscaleAddress(address) else { continue }
            if address.caseInsensitiveCompare(nodes[idx].hostAddress) == .orderedSame { continue }
            if alts.contains(where: { $0.caseInsensitiveCompare(address) == .orderedSame }) { continue }
            alts.append(address)
            changed = true
        }
        guard changed else { return }
        nodes[idx].alternateAddresses = alts
        persist()
    }

    /// Rewrites earlier event text so history follows the peer's current name.
    private func rewriteEvents(from oldName: String, to newName: String) {
        guard !oldName.isEmpty, oldName != newName else { return }
        events = events.map { event in
            guard !event.message.hasPrefix("Renamed "), event.message.contains(oldName) else { return event }
            var updated = event
            updated.message = event.message.replacingOccurrences(of: oldName, with: newName)
            return updated
        }
    }

    /// Refreshes a stored display name from a name the peer reported for itself.
    /// Identity stays the node ID plus the pinned key and fingerprint. A user-set custom label is left alone.
    @discardableResult
    func applyReportedPeerName(
        _ reported: String,
        to peerID: String,
        reportedNodeID: String,
        reportedPublicKey: String,
        reportedFingerprint: String
    ) -> Bool {
        let name = reported.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, reportedNodeID == peerID else { return false }
        guard let idx = nodes.firstIndex(where: { $0.id == peerID && !$0.isLocal }) else { return false }
        let storedKey = nodes[idx].publicKeyBase64
        let storedFP = nodes[idx].tlsFingerprint
        if !storedKey.isEmpty, !reportedPublicKey.isEmpty, storedKey != reportedPublicKey { return false }
        if !storedFP.isEmpty, !reportedFingerprint.isEmpty, storedFP != reportedFingerprint { return false }
        if storedKey.isEmpty && storedFP.isEmpty { return false }
        nodes[idx].reportedName = name
        let current = nodes[idx].displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard current.caseInsensitiveCompare(name) != .orderedSame else {
            persist()
            return false
        }
        var aliases = nodes[idx].nameAliases ?? []
        if !current.isEmpty, !aliases.contains(where: { $0.caseInsensitiveCompare(current) == .orderedSame }) {
            aliases.append(current)
        }
        nodes[idx].nameAliases = aliases
        let oldShown = current.isEmpty ? peerID : current
        nodes[idx].displayName = name
        rewriteEvents(from: oldShown, to: name)
        appendEvent("Renamed \(oldShown) → \(name)", tone: .info)
        persist()
        recomputeDerivedState()
        return true
    }

    /// Applies a previously recorded reported name, so a stale saved display name is corrected at launch.
    func migrateReportedNamesAtLaunch() {
        let pending = nodes.filter { !$0.isLocal }.compactMap { peer -> (String, String)? in
            guard let reported = peer.reportedName?.trimmingCharacters(in: .whitespacesAndNewlines), !reported.isEmpty else { return nil }
            return (peer.id, reported)
        }
        for (id, reported) in pending {
            guard let peer = nodes.first(where: { $0.id == id }) else { continue }
            applyReportedPeerName(reported, to: id, reportedNodeID: id, reportedPublicKey: peer.publicKeyBase64, reportedFingerprint: peer.tlsFingerprint)
        }
    }

    func refreshNamesFromBonjour() {
        guard let service = linkService else { return }
        let advertised = service.advertisedNodeNames()
        for (nodeID, rawName) in advertised {
            guard let peer = nodes.first(where: { $0.id == nodeID && !$0.isLocal }) else { continue }
            var name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            if let range = name.range(of: #" \(\d+\)$"#, options: .regularExpression) {
                name.removeSubrange(range)
            }
            applyReportedPeerName(name, to: nodeID, reportedNodeID: nodeID, reportedPublicKey: peer.publicKeyBase64, reportedFingerprint: peer.tlsFingerprint)
        }
    }

    func unreachableReason(for peer: FleetNode, service: OpsDeckLinkService?) -> String {
        let known = PeerAddressing.orderedUnique([peer.hostAddress] + peer.alternateAddresses)
            .filter { !$0.isEmpty && !InterfaceClassifier.isLoopbackAddress($0) }
        let tailscaleOnly = !known.isEmpty && known.allSatisfy { PeerAddressing.isTailscaleAddress($0) }
        let endpoints = service?.candidateEndpoints(for: peer) ?? known.map { (host: $0, port: peer.port) }
        let triedList = endpoints.map { "\($0.host):\($0.port)" }
        let triedText = triedList.isEmpty ? "" : " Tried " + triedList.joined(separator: ", ") + "."
        if tailscaleOnly && !InterfaceClassifier.localHasTailscaleAddress() {
            return "Reachable only over Tailscale. This Mac isn't on Tailscale." + triedText
        }
        if !triedList.isEmpty {
            return "No known address answered (tried \(triedList.count)): " + triedList.joined(separator: ", ")
        }
        let via = peer.linkType.badgeLabel
        let pretty: String
        switch peer.linkType {
        case .wifi: pretty = "Wi-Fi"
        case .ethernet: pretty = "Ethernet"
        case .thunderbolt: pretty = "Thunderbolt"
        case .tailscale: pretty = "Tailscale"
        case .vpn: pretty = "VPN"
        case .loopback: pretty = "this Mac"
        case .unknown: pretty = via
        }
        return "Last seen via \(pretty) \(peer.lastSeenLabel())"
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
            state.pairedProtectedIDs = pairedProtectedIDs.mapValues { $0.sorted() }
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


private final class SharedBool: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Bool
    init(_ initial: Bool) { storage = initial }
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return storage }
        set { lock.lock(); storage = newValue; lock.unlock() }
    }
}
