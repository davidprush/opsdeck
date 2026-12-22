import Foundation
import Network
import OpsDeckCore
import OpsDeckRoles

public struct DiscoveredPeer: Identifiable, Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let host: String
    public let port: UInt16
    public let linkType: LinkType
    public let discoveredAt: Date

    public init(
        id: String = UUID().uuidString,
        displayName: String,
        host: String,
        port: UInt16,
        linkType: LinkType,
        discoveredAt: Date = Date()
    ) {
        self.id = id
        self.displayName = displayName
        self.host = host
        self.port = port
        self.linkType = linkType
        self.discoveredAt = discoveredAt
    }
}

public enum OpsDeckPairingError: Error, LocalizedError, Sendable {
    case invalidCode
    case invalidHostOrPort
    case connectionFailed(String)
    case rejected(String)
    case fingerprintMismatch
    case invalidSignature
    case timeout

    public var errorDescription: String? {
        switch self {
        case .invalidCode: return "Pairing code must be exactly 6 numeric digits."
        case .invalidHostOrPort: return "Invalid host address or port."
        case .connectionFailed(let msg): return "Connection failed: \(msg)"
        case .rejected(let msg): return "Pairing rejected: \(msg)"
        case .fingerprintMismatch: return "TLS fingerprint did not match the pinned identity."
        case .invalidSignature: return "Peer signature verification failed."
        case .timeout: return "Peer connection timed out."
        }
    }
}

public struct OpsDeckWireMessage: Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case pairHello
        case pairChallenge
        case pairVerify
        case pairAccepted
        case pairRejected
        case statusRequest
        case statusResponse
        case rosterSync
        case rosterAck
        case unenrollNotice
        case relinkRequest
        case relinkRejected
    }

    public var kind: Kind
    public var nodeID: String
    public var displayName: String
    public var chipName: String
    public var coreSummary: String
    public var hardwareSummary: String
    public var memoryTotalGB: Double
    public var tlsFingerprint: String
    public var publicKeyBase64: String
    public var listeningPort: UInt16?
    public var hostAddress: String?
    public var nonce: String?
    public var proof: String?
    public var reason: String?
    public var fleetPSK: String?
    public var signedStatus: SignedStatusEnvelope<NodeTelemetrySnapshot>?
    public var signedRoster: SignedStatusEnvelope<FleetRosterSnapshot>?
    /// "headless" when the sending Mac runs opsdeckctl serve, "windowed" for the OpsDeck app.
    /// Outside the signed status, so builds that do not know this field still verify each other.
    public var nodeKind: String?

    public init(
        kind: Kind,
        nodeID: String,
        displayName: String = "",
        chipName: String = "",
        coreSummary: String = "",
        hardwareSummary: String = "",
        memoryTotalGB: Double = 16,
        tlsFingerprint: String = "",
        publicKeyBase64: String = "",
        listeningPort: UInt16? = nil,
        hostAddress: String? = nil,
        nonce: String? = nil,
        proof: String? = nil,
        reason: String? = nil,
        fleetPSK: String? = nil,
        signedStatus: SignedStatusEnvelope<NodeTelemetrySnapshot>? = nil,
        signedRoster: SignedStatusEnvelope<FleetRosterSnapshot>? = nil,
        nodeKind: String? = nil
    ) {
        self.kind = kind
        self.nodeID = nodeID
        self.displayName = displayName
        self.chipName = chipName
        self.coreSummary = coreSummary
        self.hardwareSummary = hardwareSummary
        self.memoryTotalGB = memoryTotalGB
        self.tlsFingerprint = tlsFingerprint
        self.publicKeyBase64 = publicKeyBase64
        self.listeningPort = listeningPort
        self.hostAddress = hostAddress
        self.nonce = nonce
        self.proof = proof
        self.reason = reason
        self.fleetPSK = fleetPSK
        self.signedStatus = signedStatus
        self.signedRoster = signedRoster
        self.nodeKind = nodeKind
    }
}

extension FleetNode {
    /// Reads a reported node kind. Nil when the other Mac did not say, so an earlier value stays.
    public static func headlessFlag(fromReported kind: String?) -> Bool? {
        switch kind {
        case NodeKind.headless.rawValue: return true
        case NodeKind.windowed.rawValue: return false
        default: return nil
        }
    }
}

public struct PairedPeerOutcome: Sendable {
    public let node: FleetNode
    /// Node kind reported by the paired Mac, or nil when it did not say.
    public let reportedNodeKind: String?
    public let verifiedStatus: SignedStatusEnvelope<NodeTelemetrySnapshot>?
    public let verifiedRoster: SignedStatusEnvelope<FleetRosterSnapshot>?
    public let fleetPSK: String

    public init(
        node: FleetNode,
        reportedNodeKind: String? = nil,
        verifiedStatus: SignedStatusEnvelope<NodeTelemetrySnapshot>?,
        verifiedRoster: SignedStatusEnvelope<FleetRosterSnapshot>?,
        fleetPSK: String
    ) {
        self.node = node
        self.reportedNodeKind = reportedNodeKind
        self.verifiedStatus = verifiedStatus
        self.verifiedRoster = verifiedRoster
        self.fleetPSK = fleetPSK
    }
}

public final class OpsDeckLinkService: @unchecked Sendable {
    public let identity: NodeIdentity
    public let localInfo: LocalHostInfo
    public private(set) var listeningPort: UInt16
    public private(set) var pairingCode: String
    public var fleetPSK: String
    /// What runs this node. Reported to linked Macs so their fleet cards can label a headless node.
    public var nodeKind: NodeKind = .windowed

    private let queue = DispatchQueue(label: "com.opsdeck.link", qos: .userInitiated)
    private let stateLock = NSLock()
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var pendingNonces: [String: String] = [:]

    public var telemetryProvider: (@Sendable () -> NodeTelemetrySnapshot)?
    public var rosterProvider: (@Sendable () -> FleetRosterSnapshot)?
    public var onPeerPaired: (@Sendable (PairedPeerOutcome) -> Void)?
    public var onRosterReceived: (@Sendable (SignedStatusEnvelope<FleetRosterSnapshot>) -> Void)?
    public var onPeerUnenrolled: (@Sendable (String) -> Void)?
    /// A Mac that removed this one undid that. Returns true when this Mac accepts the link again.
    public var onRelinkRequested: (@Sendable (SignedStatusEnvelope<FleetRosterSnapshot>) async -> Bool)?
    /// A Mac checked this one and sent its own signed status along.
    public var onStatusReceived: (@Sendable (SignedStatusEnvelope<NodeTelemetrySnapshot>) -> Void)?
    /// A linked Mac reached this one. Second value: the node kind it reported, or nil.
    public var onPeerKindReceived: (@Sendable (String, String?) -> Void)?
    public private(set) var isListening = false
    public var onDiscoveredPeersChanged: (@Sendable ([DiscoveredPeer]) -> Void)?

    private var discoveredPeers: [String: DiscoveredPeer] = [:]

    public init(
        identity: NodeIdentity,
        localInfo: LocalHostInfo = LocalHostDetector.detect(),
        preferredPort: UInt16 = OpsDeckConstants.defaultPort,
        fleetPSK: String = PairingCodeAuth.generateFleetPSK(),
        pairingCode: String = PairingCodeAuth.generateSixDigitCode()
    ) {
        self.identity = identity
        self.localInfo = localInfo
        self.listeningPort = preferredPort
        self.pairingCode = pairingCode
        self.fleetPSK = fleetPSK
    }

    public func regeneratePairingCode() -> String {
        stateLock.lock()
        defer { stateLock.unlock() }
        pairingCode = PairingCodeAuth.generateSixDigitCode()
        return pairingCode
    }

    public func currentPairingCode() -> String {
        stateLock.lock()
        defer { stateLock.unlock() }
        return pairingCode
    }

    public func start(enableBonjour: Bool = true) throws {
        stop()
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let nwPort = NWEndpoint.Port(rawValue: listeningPort) ?? NWEndpoint.Port(integerLiteral: OpsDeckConstants.defaultPort)
        let listener = try NWListener(using: params, on: nwPort)

        if enableBonjour {
            listener.service = NWListener.Service(
                name: localInfo.displayName,
                type: OpsDeckConstants.bonjourServiceType
            )
        }

        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            self.stateLock.withLock {
                if case .ready = state, let actualPort = listener.port?.rawValue {
                    self.listeningPort = actualPort
                    self.isListening = true
                } else {
                    self.isListening = false
                }
            }
        }

        listener.newConnectionHandler = { [weak self] conn in
            self?.handleIncomingConnection(conn)
        }
        listener.start(queue: queue)
        self.listener = listener

        if enableBonjour {
            startBrowser()
        }
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
    }

    private func startBrowser() {
        let descriptor = NWBrowser.Descriptor.bonjour(type: OpsDeckConstants.bonjourServiceType, domain: nil)
        let params = NWParameters()
        params.includePeerToPeer = true
        let browser = NWBrowser(for: descriptor, using: params)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            var next: [String: DiscoveredPeer] = [:]
            for result in results {
                if case .service(let name, _, _, _) = result.endpoint {
                    if name == self.localInfo.displayName { continue }
                    let link = InterfaceClassifier.preferredLinkType()
                    let peer = DiscoveredPeer(
                        id: name,
                        displayName: name,
                        host: "\(name).local",
                        port: OpsDeckConstants.defaultPort,
                        linkType: link
                    )
                    next[name] = peer
                }
            }
            self.stateLock.lock()
            self.discoveredPeers = next
            let list = Array(next.values).sorted { $0.displayName < $1.displayName }
            self.stateLock.unlock()
            self.onDiscoveredPeersChanged?(list)
        }
        browser.start(queue: queue)
        self.browser = browser
    }

    // MARK: - Outgoing Client Operations

    public func pairWithPeer(
        host: String,
        port: UInt16,
        code: String,
        expectedFingerprint: String? = nil,
        timeoutSeconds: TimeInterval = 8
    ) async throws -> PairedPeerOutcome {
        let cleanCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard PairingCodeAuth.isValidSixDigitCode(cleanCode) else {
            throw OpsDeckPairingError.invalidCode
        }
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHost.isEmpty, port > 0 else {
            throw OpsDeckPairingError.invalidHostOrPort
        }

        let conn = try await connect(host: cleanHost, port: port, timeoutSeconds: timeoutSeconds)
        defer { conn.cancel() }

        let hello = OpsDeckWireMessage(
            kind: .pairHello,
            nodeID: identity.nodeID,
            displayName: localInfo.displayName,
            chipName: localInfo.chipName,
            coreSummary: localInfo.coreSummary,
            hardwareSummary: localInfo.hardwareSummary,
            memoryTotalGB: localInfo.memoryTotalGB,
            tlsFingerprint: identity.tlsFingerprint,
            publicKeyBase64: identity.publicKeyBase64,
            listeningPort: listeningPort,
            hostAddress: cleanHost
        )
        try await sendFramed(hello, over: conn)

        let challenge = try await receiveFramed(over: conn, timeoutSeconds: timeoutSeconds)
        guard challenge.kind == .pairChallenge, let nonce = challenge.nonce else {
            throw OpsDeckPairingError.rejected(challenge.reason ?? "Unexpected handshake response")
        }

        if let expected = expectedFingerprint?.trimmingCharacters(in: .whitespacesAndNewlines),
           !expected.isEmpty,
           !challenge.tlsFingerprint.lowercased().hasPrefix(expected.lowercased().replacingOccurrences(of: ":", with: "")) {
            throw OpsDeckPairingError.fingerprintMismatch
        }

        let proof = PairingCodeAuth.computeProof(
            code: cleanCode,
            nonce: nonce,
            clientFingerprint: identity.tlsFingerprint,
            serverFingerprint: challenge.tlsFingerprint
        )

        let signedStatus = try? identity.sign(telemetryProvider?() ?? NodeTelemetrySnapshot(ramTotalGB: localInfo.memoryTotalGB))
        let signedRoster = try? identity.sign(rosterProvider?() ?? FleetRosterSnapshot(fleetEpoch: 1, members: []))

        let verifyMsg = OpsDeckWireMessage(
            kind: .pairVerify,
            nodeID: identity.nodeID,
            displayName: localInfo.displayName,
            chipName: localInfo.chipName,
            coreSummary: localInfo.coreSummary,
            hardwareSummary: localInfo.hardwareSummary,
            memoryTotalGB: localInfo.memoryTotalGB,
            tlsFingerprint: identity.tlsFingerprint,
            publicKeyBase64: identity.publicKeyBase64,
            listeningPort: listeningPort,
            nonce: nonce,
            proof: proof,
            signedStatus: signedStatus,
            signedRoster: signedRoster,
            nodeKind: nodeKind.rawValue
        )
        try await sendFramed(verifyMsg, over: conn)

        let reply = try await receiveFramed(over: conn, timeoutSeconds: timeoutSeconds)
        guard reply.kind == .pairAccepted else {
            throw OpsDeckPairingError.rejected(reply.reason ?? "Pairing code rejected by remote Mac")
        }

        if let st = reply.signedStatus, !st.verify(expectedFingerprint: reply.tlsFingerprint) {
            throw OpsDeckPairingError.invalidSignature
        }
        if let sr = reply.signedRoster, !sr.verify(expectedFingerprint: reply.tlsFingerprint) {
            throw OpsDeckPairingError.invalidSignature
        }

        let detectedLink: LinkType = InterfaceClassifier.isLoopbackAddress(cleanHost)
            ? .loopback
            : InterfaceClassifier.preferredLinkType()

        let peerNode = FleetNode(
            id: reply.nodeID,
            displayName: reply.displayName.isEmpty ? cleanHost : reply.displayName,
            chipName: reply.chipName.isEmpty ? "Apple Silicon" : reply.chipName,
            coreSummary: reply.coreSummary,
            hardwareSummary: reply.hardwareSummary,
            memoryTotalGB: reply.memoryTotalGB,
            hostAddress: cleanHost,
            port: reply.listeningPort ?? port,
            linkType: detectedLink,
            linkDetail: "via \(detectedLink.badgeLabel) to \(localInfo.displayName)",
            linkRTTMs: 1.0,
            tlsFingerprint: reply.tlsFingerprint,
            publicKeyBase64: reply.publicKeyBase64,
            isLocal: false,
            reachability: .online,
            consecutiveMisses: 0,
            lastSeen: Date(),
            telemetry: reply.signedStatus?.payload ?? NodeTelemetrySnapshot(ramTotalGB: reply.memoryTotalGB)
        )

        var reportedPeer = peerNode
        reportedPeer.runsHeadless = FleetNode.headlessFlag(fromReported: reply.nodeKind)
        return PairedPeerOutcome(
            node: reportedPeer,
            reportedNodeKind: reply.nodeKind,
            verifiedStatus: reply.signedStatus,
            verifiedRoster: reply.signedRoster,
            fleetPSK: reply.fleetPSK ?? fleetPSK
        )
    }

    /// Asks a Mac for its status. With localStatus, that Mac also learns this one's status, so one working direction is enough.
    public func probePeerStatus(
        node: FleetNode,
        localStatus: NodeTelemetrySnapshot? = nil,
        timeoutSeconds: TimeInterval = 3.0
    ) async throws -> (telemetry: NodeTelemetrySnapshot, rttMs: Double, roster: SignedStatusEnvelope<FleetRosterSnapshot>?, nodeKind: String?) {
        let start = Date()
        let conn = try await connect(host: node.hostAddress, port: node.port, timeoutSeconds: timeoutSeconds)
        defer { conn.cancel() }

        let req = OpsDeckWireMessage(
            kind: .statusRequest,
            nodeID: identity.nodeID,
            tlsFingerprint: identity.tlsFingerprint,
            publicKeyBase64: identity.publicKeyBase64,
            fleetPSK: fleetPSK,
            signedStatus: try localStatus.map { try identity.sign($0) },
            nodeKind: nodeKind.rawValue
        )
        try await sendFramed(req, over: conn)
        let resp = try await receiveFramed(over: conn, timeoutSeconds: timeoutSeconds)
        guard resp.kind == .statusResponse, let env = resp.signedStatus else {
            throw OpsDeckPairingError.rejected(resp.reason ?? "Invalid status response")
        }
        guard env.verify(expectedFingerprint: node.tlsFingerprint) else {
            throw OpsDeckPairingError.invalidSignature
        }
        if let sr = resp.signedRoster, !sr.verify(expectedFingerprint: node.tlsFingerprint) {
            throw OpsDeckPairingError.invalidSignature
        }
        let rtt = max(0.2, Date().timeIntervalSince(start) * 1000.0)
        return (env.payload, rtt, resp.signedRoster, resp.nodeKind)
    }

    public func syncRoster(_ snapshot: FleetRosterSnapshot, to node: FleetNode, timeoutSeconds: TimeInterval = 3.0) async throws {
        let conn = try await connect(host: node.hostAddress, port: node.port, timeoutSeconds: timeoutSeconds)
        defer { conn.cancel() }
        let signed = try identity.sign(snapshot)
        let msg = OpsDeckWireMessage(
            kind: .rosterSync,
            nodeID: identity.nodeID,
            tlsFingerprint: identity.tlsFingerprint,
            publicKeyBase64: identity.publicKeyBase64,
            fleetPSK: fleetPSK,
            signedRoster: signed
        )
        try await sendFramed(msg, over: conn)
        _ = try? await receiveFramed(over: conn, timeoutSeconds: timeoutSeconds)
    }

    public func notifyUnenroll(target: FleetNode, timeoutSeconds: TimeInterval = 2.0) async {
        guard let conn = try? await connect(host: target.hostAddress, port: target.port, timeoutSeconds: timeoutSeconds) else {
            return
        }
        defer { conn.cancel() }
        let msg = OpsDeckWireMessage(
            kind: .unenrollNotice,
            nodeID: identity.nodeID,
            tlsFingerprint: identity.tlsFingerprint,
            reason: "Removed from fleet",
            fleetPSK: fleetPSK
        )
        try? await sendFramed(msg, over: conn)
    }

    /// Asks a Mac that this one removed and then restored to link again. False means it refused.
    public func requestRelink(_ snapshot: FleetRosterSnapshot, to node: FleetNode, timeoutSeconds: TimeInterval = 3.0) async throws -> Bool {
        let conn = try await connect(host: node.hostAddress, port: node.port, timeoutSeconds: timeoutSeconds)
        defer { conn.cancel() }
        let msg = OpsDeckWireMessage(
            kind: .relinkRequest,
            nodeID: identity.nodeID,
            tlsFingerprint: identity.tlsFingerprint,
            publicKeyBase64: identity.publicKeyBase64,
            signedRoster: try identity.sign(snapshot)
        )
        try await sendFramed(msg, over: conn)
        return try await receiveFramed(over: conn, timeoutSeconds: timeoutSeconds).kind == .rosterAck
    }

    /// The name of the OpsDeck node that answers on this Mac's port, or nil when none does.
    public static func localNodeName(port: UInt16) async -> String? {
        let probe = OpsDeckLinkService(identity: NodeIdentity(), pairingCode: "")
        guard let conn = try? await probe.connect(host: "127.0.0.1", port: port, timeoutSeconds: 2) else { return nil }
        defer { conn.cancel() }
        let request = OpsDeckWireMessage(kind: .statusRequest, nodeID: probe.identity.nodeID)
        guard (try? await probe.sendFramed(request, over: conn)) != nil,
              let reply = try? await probe.receiveFramed(over: conn, timeoutSeconds: 2),
              reply.kind == .statusResponse else { return nil }
        return reply.displayName
    }

    // MARK: - Incoming Connection Handler

    private func handleIncomingConnection(_ conn: NWConnection) {
        conn.start(queue: queue)
        Task { [weak self] in
            guard let self else { conn.cancel(); return }
            defer { conn.cancel() }
            do {
                let first = try await self.receiveFramed(over: conn, timeoutSeconds: 8)
                switch first.kind {
                case .pairHello:
                    try await self.handlePairingServer(hello: first, over: conn)
                case .statusRequest:
                    if let status = first.signedStatus, status.verify() {
                        self.onStatusReceived?(status)
                        self.onPeerKindReceived?(status.signerNodeID, first.nodeKind)
                    }
                    let snap = self.telemetryProvider?() ?? NodeTelemetrySnapshot(ramTotalGB: self.localInfo.memoryTotalGB)
                    let signedStatus = try self.identity.sign(snap)
                    let signedRoster = self.rosterProvider.flatMap { try? self.identity.sign($0()) }
                    let resp = OpsDeckWireMessage(
                        kind: .statusResponse,
                        nodeID: self.identity.nodeID,
                        displayName: self.localInfo.displayName,
                        tlsFingerprint: self.identity.tlsFingerprint,
                        publicKeyBase64: self.identity.publicKeyBase64,
                        signedStatus: signedStatus,
                        signedRoster: signedRoster,
                        nodeKind: self.nodeKind.rawValue
                    )
                    try await self.sendFramed(resp, over: conn)
                case .rosterSync:
                    if let sr = first.signedRoster, sr.verify(expectedFingerprint: first.tlsFingerprint) {
                        self.onRosterReceived?(sr)
                    }
                    let ack = OpsDeckWireMessage(kind: .rosterAck, nodeID: self.identity.nodeID, tlsFingerprint: self.identity.tlsFingerprint)
                    try await self.sendFramed(ack, over: conn)
                case .unenrollNotice:
                    self.onPeerUnenrolled?(first.nodeID)
                case .relinkRequest:
                    var accepted = false
                    if let sr = first.signedRoster, sr.verify(), let handler = self.onRelinkRequested {
                        accepted = await handler(sr)
                    }
                    let reply = OpsDeckWireMessage(
                        kind: accepted ? .rosterAck : .relinkRejected,
                        nodeID: self.identity.nodeID,
                        tlsFingerprint: self.identity.tlsFingerprint
                    )
                    try await self.sendFramed(reply, over: conn)
                default:
                    break
                }
            } catch {
                // Connection closed or invalid message; drop cleanly.
            }
        }
    }

    private func handlePairingServer(hello: OpsDeckWireMessage, over conn: NWConnection) async throws {
        let nonce = PairingCodeAuth.generateNonce()
        let activeCode: String = stateLock.withLock {
            pendingNonces[hello.nodeID] = nonce
            return pairingCode
        }

        let challenge = OpsDeckWireMessage(
            kind: .pairChallenge,
            nodeID: identity.nodeID,
            displayName: localInfo.displayName,
            chipName: localInfo.chipName,
            coreSummary: localInfo.coreSummary,
            hardwareSummary: localInfo.hardwareSummary,
            memoryTotalGB: localInfo.memoryTotalGB,
            tlsFingerprint: identity.tlsFingerprint,
            publicKeyBase64: identity.publicKeyBase64,
            listeningPort: listeningPort,
            nonce: nonce
        )
        try await sendFramed(challenge, over: conn)

        let verifyMsg = try await receiveFramed(over: conn, timeoutSeconds: 8)
        guard verifyMsg.kind == .pairVerify,
              let proof = verifyMsg.proof,
              PairingCodeAuth.verifyProof(
                proof,
                code: activeCode,
                nonce: nonce,
                clientFingerprint: verifyMsg.tlsFingerprint,
                serverFingerprint: identity.tlsFingerprint
              ) else {
            let reject = OpsDeckWireMessage(
                kind: .pairRejected,
                nodeID: identity.nodeID,
                reason: "Invalid 6-digit pairing code."
            )
            try? await sendFramed(reject, over: conn)
            return
        }

        if let st = verifyMsg.signedStatus, !st.verify(expectedFingerprint: verifyMsg.tlsFingerprint) {
            let reject = OpsDeckWireMessage(kind: .pairRejected, nodeID: identity.nodeID, reason: "Invalid status signature.")
            try? await sendFramed(reject, over: conn)
            return
        }
        if let sr = verifyMsg.signedRoster, !sr.verify(expectedFingerprint: verifyMsg.tlsFingerprint) {
            let reject = OpsDeckWireMessage(kind: .pairRejected, nodeID: identity.nodeID, reason: "Invalid roster signature.")
            try? await sendFramed(reject, over: conn)
            return
        }

        let localTelemetry = telemetryProvider?() ?? NodeTelemetrySnapshot(ramTotalGB: localInfo.memoryTotalGB)
        let signedStatus = try identity.sign(localTelemetry)
        let signedRoster = rosterProvider.flatMap { try? identity.sign($0()) }

        let accepted = OpsDeckWireMessage(
            kind: .pairAccepted,
            nodeID: identity.nodeID,
            displayName: localInfo.displayName,
            chipName: localInfo.chipName,
            coreSummary: localInfo.coreSummary,
            hardwareSummary: localInfo.hardwareSummary,
            memoryTotalGB: localInfo.memoryTotalGB,
            tlsFingerprint: identity.tlsFingerprint,
            publicKeyBase64: identity.publicKeyBase64,
            listeningPort: listeningPort,
            fleetPSK: fleetPSK,
            signedStatus: signedStatus,
            signedRoster: signedRoster,
            nodeKind: nodeKind.rawValue
        )
        try await sendFramed(accepted, over: conn)

        // Extract remote host
        let remoteHost: String
        if case .hostPort(let host, _) = conn.endpoint {
            remoteHost = "\(host)"
        } else {
            remoteHost = hello.hostAddress ?? "127.0.0.1"
        }

        let peerNode = FleetNode(
            id: verifyMsg.nodeID,
            displayName: verifyMsg.displayName.isEmpty ? remoteHost : verifyMsg.displayName,
            chipName: verifyMsg.chipName.isEmpty ? "Apple Silicon" : verifyMsg.chipName,
            coreSummary: verifyMsg.coreSummary,
            hardwareSummary: verifyMsg.hardwareSummary,
            memoryTotalGB: verifyMsg.memoryTotalGB,
            hostAddress: remoteHost,
            port: verifyMsg.listeningPort ?? OpsDeckConstants.defaultPort,
            linkType: InterfaceClassifier.isLoopbackAddress(remoteHost) ? .loopback : InterfaceClassifier.preferredLinkType(),
            tlsFingerprint: verifyMsg.tlsFingerprint,
            publicKeyBase64: verifyMsg.publicKeyBase64,
            isLocal: false,
            reachability: .online,
            consecutiveMisses: 0,
            lastSeen: Date(),
            telemetry: verifyMsg.signedStatus?.payload ?? NodeTelemetrySnapshot(ramTotalGB: verifyMsg.memoryTotalGB)
        )

        var reportedPeer = peerNode
        reportedPeer.runsHeadless = FleetNode.headlessFlag(fromReported: verifyMsg.nodeKind)
        onPeerPaired?(PairedPeerOutcome(
            node: reportedPeer,
            reportedNodeKind: verifyMsg.nodeKind,
            verifiedStatus: verifyMsg.signedStatus,
            verifiedRoster: verifyMsg.signedRoster,
            fleetPSK: fleetPSK
        ))
    }

    // MARK: - Framed TCP Helpers

    private func connect(host: String, port: UInt16, timeoutSeconds: TimeInterval) async throws -> NWConnection {
        let nwPort = NWEndpoint.Port(rawValue: port) ?? NWEndpoint.Port(integerLiteral: OpsDeckConstants.defaultPort)
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)

        return try await withCheckedThrowingContinuation { cont in
            let gate = OnceContinuation(cont)
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    gate.resume(.success(conn))
                case .failed(let err):
                    gate.resume(.failure(OpsDeckPairingError.connectionFailed(err.localizedDescription)))
                case .cancelled:
                    gate.resume(.failure(OpsDeckPairingError.connectionFailed("Connection cancelled")))
                default:
                    break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                gate.resume(.failure(OpsDeckPairingError.timeout))
            }
        }
    }

    private func sendFramed(_ message: OpsDeckWireMessage, over conn: NWConnection) async throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let body = try encoder.encode(message)
        var length = UInt32(body.count).bigEndian
        var framed = Data(bytes: &length, count: 4)
        framed.append(body)

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            conn.send(content: framed, completion: .contentProcessed { error in
                if let error {
                    cont.resume(throwing: OpsDeckPairingError.connectionFailed(error.localizedDescription))
                } else {
                    cont.resume()
                }
            })
        }
    }

    private func receiveFramed(over conn: NWConnection, timeoutSeconds: TimeInterval) async throws -> OpsDeckWireMessage {
        let header = try await receiveExact(4, over: conn, timeoutSeconds: timeoutSeconds)
        let length = header.withUnsafeBytes { $0.load(as: UInt32.self).bigEndian }
        guard length > 0 && length <= 4_194_304 else {
            throw OpsDeckPairingError.connectionFailed("Invalid frame length \(length)")
        }
        let body = try await receiveExact(Int(length), over: conn, timeoutSeconds: timeoutSeconds)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(OpsDeckWireMessage.self, from: body)
    }

    private func receiveExact(_ count: Int, over conn: NWConnection, timeoutSeconds: TimeInterval) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            let gate = OnceContinuation(cont)
            conn.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                if let error {
                    gate.resume(.failure(OpsDeckPairingError.connectionFailed(error.localizedDescription)))
                } else if let data, data.count == count {
                    gate.resume(.success(data))
                } else {
                    gate.resume(.failure(OpsDeckPairingError.connectionFailed("Unexpected EOF")))
                }
            }
            queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                gate.resume(.failure(OpsDeckPairingError.timeout))
            }
        }
    }
}

private final class OnceContinuation<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func resume(_ result: sending Result<T, Error>) {
        let cont: CheckedContinuation<T, Error>? = lock.withLock {
            let c = continuation
            continuation = nil
            return c
        }
        cont?.resume(with: result)
    }
}
