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
        case .fingerprintMismatch: return "Key fingerprint did not match the expected identity."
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
        /// The receiver's fresh nonce for an unenroll notice.
        case unenrollChallenge
        /// The sender's dedicated signed unenroll statement, bound to that nonce.
        case unenrollConfirm
        case relinkRequest
        case relinkRejected
        /// The receiver's fresh nonce for a relink request.
        case relinkChallenge
        /// The sender's dedicated signed relink statement, bound to that nonce.
        case relinkConfirm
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
    /// The sender's node kind, signed by the sender on its own. The card trusts only this, never the unsigned nodeKind.
    public var signedNodeKind: SignedStatusEnvelope<NodeKindStatement>?
    /// Signature over this exchange's challenge nonce and both fingerprints. Older builds ignore it and do not send it.
    public var pairingBinding: String?
    /// The sender's signed unenroll statement. A signed status is never accepted in its place.
    public var signedUnenroll: SignedStatusEnvelope<UnenrollStatement>?
    /// The sender's signed relink statement. A signed roster is never accepted in its place.
    public var signedRelink: SignedStatusEnvelope<RelinkStatement>?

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
        nodeKind: String? = nil,
        signedNodeKind: SignedStatusEnvelope<NodeKindStatement>? = nil,
        pairingBinding: String? = nil,
        signedUnenroll: SignedStatusEnvelope<UnenrollStatement>? = nil,
        signedRelink: SignedStatusEnvelope<RelinkStatement>? = nil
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
        self.signedNodeKind = signedNodeKind
        self.pairingBinding = pairingBinding
        self.signedUnenroll = signedUnenroll
        self.signedRelink = signedRelink
    }
}

extension FleetNode {
    /// Reads a reported node kind. Nil when the other Mac did not say, so an earlier value stays.
    /// The kind a linked Mac confirmed with its own signature: true for headless, false for windowed.
    /// Nil when the signed statement is missing, invalid, from another Mac or identity, or names an unknown kind.
    /// The unsigned wire nodeKind is never used.
    public static func verifiedHeadless(
        from statement: SignedStatusEnvelope<NodeKindStatement>?,
        peerID: String,
        fingerprint: String
    ) -> Bool? {
        guard let statement,
              statement.signerNodeID == peerID,
              statement.verify(expectedFingerprint: fingerprint),
              statement.payload.purpose == NodeKindStatement.expectedPurpose else { return nil }
        return headlessFlag(fromReported: statement.payload.nodeKind)
    }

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
    /// TLS credential for this process, made on first use. Its certificate is bound to this node's Ed25519 identity.
    private var tlsCredential: LinkTLSCredential?
    private let tlsLock = NSLock()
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
    /// A linked Mac sent a signed unenroll notice. The controller accepts it only from that Mac's stored identity.
    /// A linked Mac confirmed an unenroll with a dedicated statement bound to this receiver's nonce.
    public var onPeerUnenrolled: (@Sendable (SignedStatusEnvelope<UnenrollStatement>) -> Void)?
    /// A Mac that removed this one undid that. Returns true when this Mac accepts the link again.
    /// A Mac confirmed a relink with a dedicated statement bound to this receiver's nonce.
    public var onRelinkRequested: (@Sendable (SignedStatusEnvelope<RelinkStatement>) async -> Bool)?
    /// A Mac checked this one and sent its own signed status along.
    public var onStatusReceived: (@Sendable (SignedStatusEnvelope<NodeTelemetrySnapshot>) -> Void)?
    /// A linked Mac reached this one. Second value: the node kind it reported, or nil.
    /// A linked Mac reached this one. First value: the signer ID claimed in its status. Second: its signed kind statement, if any.
    /// The receiver checks the statement against the identity it stored for that linked Mac.
    public var onPeerKindReceived: (@Sendable (String, SignedStatusEnvelope<NodeKindStatement>?) -> Void)?
    public private(set) var isListening = false
    public var onDiscoveredPeersChanged: (@Sendable ([DiscoveredPeer]) -> Void)?

    private var discoveredPeers: [String: DiscoveredPeer] = [:]
    private var browsedServices: [String: (name: String, type: String, domain: String)] = [:]
    private var resolvedServices: [String: (host: String, port: UInt16)] = [:]
    private var serviceResolvers: [String: BonjourServiceResolver] = [:]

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

    /// This node's kind, signed on its own. Nil if signing fails; the card then shows the kind as unknown.
    func signedKindStatement() -> SignedStatusEnvelope<NodeKindStatement>? {
        try? identity.sign(NodeKindStatement(nodeKind: nodeKind.rawValue))
    }

    func tlsCredentialOrThrow() throws -> LinkTLSCredential {
        tlsLock.lock()
        defer { tlsLock.unlock() }
        if let tlsCredential { return tlsCredential }
        let made = try LinkTLSCredential(identity: identity)
        tlsCredential = made
        return made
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
        // Implicit TLS: the handshake starts as soon as the TCP connection opens. There is no plain mode.
        let params = LinkTLS.parameters(credential: try tlsCredentialOrThrow(), expectedPublicKey: nil, queue: queue)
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
        if let listener {
            let gate = DispatchSemaphore(value: 0)
            listener.stateUpdateHandler = { state in
                if case .cancelled = state { gate.signal() }
            }
            listener.cancel()
            // Return only once the port is released, so a stopped node no longer answers probes.
            _ = gate.wait(timeout: .now() + 2)
        }
        listener = nil
        browser?.cancel()
        browser = nil
        stateLock.lock()
        browsedServices = [:]
        resolvedServices = [:]
        stateLock.unlock()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let resolvers = Array(self.serviceResolvers.values)
            self.serviceResolvers = [:]
            self.stateLock.unlock()
            resolvers.forEach { $0.cancel() }
        }
    }

    private func startBrowser() {
        let descriptor = NWBrowser.Descriptor.bonjour(type: OpsDeckConstants.bonjourServiceType, domain: nil)
        let params = NWParameters()
        params.includePeerToPeer = true
        let browser = NWBrowser(for: descriptor, using: params)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            var seen: [String: (name: String, type: String, domain: String)] = [:] 
            for result in results {
                if case .service(let name, let type, let domain, _) = result.endpoint {
                    // This Mac's own advertisement is left out after resolving, by host and port,
                    // because Bonjour may have renamed either instance.
                    seen[name] = (name, type, domain)
                }
            }
            self.stateLock.lock()
            self.browsedServices = seen
            // Forget services that went away.
            for gone in self.resolvedServices.keys where seen[gone] == nil {
                self.resolvedServices[gone] = nil
            }
            let toResolve = seen.filter { self.resolvedServices[$0.key] == nil && self.serviceResolvers[$0.key] == nil }
            self.stateLock.unlock()
            for (_, svc) in toResolve {
                self.resolveService(name: svc.name, type: svc.type, domain: svc.domain)
            }
            self.publishDiscoveredPeers()
        }
        browser.start(queue: queue)
        self.browser = browser
    }

    /// Looks up the host name and port a nearby Bonjour service actually advertises.
    /// The browse result alone carries only the service instance name, which can differ from the
    /// host name (for example "Mac Studio (2)" when two nodes run on one Mac) and says nothing about the port.
    private func resolveService(name: String, type: String, domain: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let resolver = BonjourServiceResolver(domain: domain, type: type, name: name) { [weak self] host, port in
                guard let self else { return }
                self.stateLock.lock()
                self.serviceResolvers[name] = nil
                if let host, let port, self.browsedServices[name] != nil {
                    self.resolvedServices[name] = (host, port)
                }
                self.stateLock.unlock()
                self.publishDiscoveredPeers()
            }
            self.stateLock.lock()
            self.serviceResolvers[name] = resolver
            self.stateLock.unlock()
            resolver.start()
        }
    }

    static func isThisMacHost(_ host: String, localName: String) -> Bool {
        func base(_ s: String) -> String {
            var t = s.lowercased()
            if t.hasSuffix(".") { t.removeLast() }
            if t.hasSuffix(".local") { t.removeLast(".local".count) }
            return t
        }
        let h = base(host)
        if h == base(localName) { return true }
        if h == "localhost" || h == "127.0.0.1" || h == "::1" { return true }
        if let local = Host.current().localizedName, h == base(local) { return true }
        if let names = Host.current().names.map({ base($0) }) as [String]?, names.contains(h) { return true }
        return false
    }

    /// Publishes nearby services whose host and port have been resolved. A service that could not be
    /// resolved is left out, because filling the Add Mac form with a guessed host or the default port
    /// sends Link Mac to the wrong place.
    private func publishDiscoveredPeers() {
        stateLock.lock()
        var next: [String: DiscoveredPeer] = [:]
        for (name, _) in browsedServices {
            guard let resolved = resolvedServices[name] else { continue }
            // This Mac's own advertisement. Bonjour renames it (for example "Mac Studio (2)") when another
            // node on this Mac already registered the same name, so the instance name alone does not identify it.
            if resolved.port == listeningPort, Self.isThisMacHost(resolved.host, localName: localInfo.displayName) { continue }
            next[name] = DiscoveredPeer(
                id: name,
                displayName: name,
                host: resolved.host,
                port: resolved.port,
                linkType: InterfaceClassifier.preferredLinkType()
            )
        }
        discoveredPeers = next
        let list = Array(next.values).sorted { $0.displayName < $1.displayName }
        stateLock.unlock()
        onDiscoveredPeersChanged?(list)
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
        // The server's TLS certificate must be bound to the Ed25519 identity it claims in this exchange.
        guard let serverTLSKey = LinkTLS.peerBoundKey(conn),
              let claimed = Data(base64Encoded: challenge.publicKeyBase64), serverTLSKey == claimed else {
            throw OpsDeckPairingError.fingerprintMismatch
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
            nodeKind: nodeKind.rawValue,
            signedNodeKind: signedKindStatement(),
            pairingBinding: identity.signPairingBinding(role: "client", nonce: nonce, clientFingerprint: identity.tlsFingerprint,
                                                        serverFingerprint: challenge.tlsFingerprint)
        )
        try await sendFramed(verifyMsg, over: conn)

        let reply = try await receiveFramed(over: conn, timeoutSeconds: timeoutSeconds)
        guard reply.kind == .pairAccepted else {
            throw OpsDeckPairingError.rejected(reply.reason ?? "Pairing code rejected by remote Mac")
        }

        // The server must prove it holds its key for this exchange, bound to its own challenge nonce.
        guard NodeIdentity.verifyPairingBinding(reply.pairingBinding, publicKeyBase64: reply.publicKeyBase64, role: "server", nonce: nonce,
                                                clientFingerprint: identity.tlsFingerprint, serverFingerprint: reply.tlsFingerprint) else {
            throw OpsDeckPairingError.invalidSignature
        }
        // The server must prove it holds the key for the identity it claims.
        guard let st = reply.signedStatus, st.verify(expectedFingerprint: reply.tlsFingerprint),
              !reply.publicKeyBase64.isEmpty, st.signerPublicKeyBase64 == reply.publicKeyBase64 else {
            throw OpsDeckPairingError.invalidSignature
        }
        if let sr = reply.signedRoster, !sr.verify(expectedFingerprint: reply.tlsFingerprint) {
            throw OpsDeckPairingError.invalidSignature
        }
        guard let acceptedKey = Data(base64Encoded: reply.publicKeyBase64), acceptedKey == serverTLSKey else {
            throw OpsDeckPairingError.fingerprintMismatch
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
        reportedPeer.runsHeadless = FleetNode.verifiedHeadless(from: reply.signedNodeKind, peerID: reply.nodeID, fingerprint: reply.tlsFingerprint)
        reportedPeer.kindVerified = reportedPeer.runsHeadless == nil ? nil : true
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
    ) async throws -> (telemetry: NodeTelemetrySnapshot, rttMs: Double, roster: SignedStatusEnvelope<FleetRosterSnapshot>?, verifiedHeadless: Bool?) {
        let start = Date()
        let conn = try await connect(host: node.hostAddress, port: node.port, timeoutSeconds: timeoutSeconds,
                                     expectedPublicKey: node.publicKeyBase64)
        defer { conn.cancel() }

        let req = OpsDeckWireMessage(
            kind: .statusRequest,
            nodeID: identity.nodeID,
            tlsFingerprint: identity.tlsFingerprint,
            publicKeyBase64: identity.publicKeyBase64,
            fleetPSK: fleetPSK,
            signedStatus: try localStatus.map { try identity.sign($0) },
            nodeKind: nodeKind.rawValue,
            signedNodeKind: signedKindStatement()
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
        let verified = FleetNode.verifiedHeadless(from: resp.signedNodeKind, peerID: node.id, fingerprint: node.tlsFingerprint)
        return (env.payload, rtt, resp.signedRoster, verified)
    }

    public func syncRoster(_ snapshot: FleetRosterSnapshot, to node: FleetNode, timeoutSeconds: TimeInterval = 3.0) async throws {
        let conn = try await connect(host: node.hostAddress, port: node.port, timeoutSeconds: timeoutSeconds,
                                     expectedPublicKey: node.publicKeyBase64)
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

    /// Tells a Mac that this one removed it. The receiver answers with a fresh nonce, and this one signs
    /// a dedicated unenroll statement over that nonce, both fingerprints and the purpose.
    public func notifyUnenroll(target: FleetNode, timeoutSeconds: TimeInterval = 2.0) async {
        guard let conn = try? await connect(host: target.hostAddress, port: target.port, timeoutSeconds: timeoutSeconds,
                                            expectedPublicKey: target.publicKeyBase64) else {
            return
        }
        defer { conn.cancel() }
        let msg = OpsDeckWireMessage(
            kind: .unenrollNotice,
            nodeID: identity.nodeID,
            tlsFingerprint: identity.tlsFingerprint,
            publicKeyBase64: identity.publicKeyBase64,
            reason: "Removed from fleet",
            fleetPSK: fleetPSK
        )
        guard (try? await sendFramed(msg, over: conn)) != nil,
              let challenge = try? await receiveFramed(over: conn, timeoutSeconds: timeoutSeconds),
              challenge.kind == .unenrollChallenge, let nonce = challenge.nonce, !nonce.isEmpty,
              challenge.tlsFingerprint == target.tlsFingerprint || target.tlsFingerprint.isEmpty else { return }
        guard let signed = try? identity.sign(UnenrollStatement(
            senderFingerprint: identity.tlsFingerprint,
            receiverFingerprint: challenge.tlsFingerprint,
            nonce: nonce
        )) else { return }
        let confirm = OpsDeckWireMessage(
            kind: .unenrollConfirm,
            nodeID: identity.nodeID,
            tlsFingerprint: identity.tlsFingerprint,
            publicKeyBase64: identity.publicKeyBase64,
            signedUnenroll: signed
        )
        try? await sendFramed(confirm, over: conn)
        _ = try? await receiveFramed(over: conn, timeoutSeconds: timeoutSeconds)
    }

    /// Asks a Mac that this one removed and then restored to link again. False means it refused.
    /// The request itself proves nothing. The receiver answers with a fresh nonce, and this one signs
    /// a dedicated relink statement over that nonce, both fingerprints and the purpose.
    public func requestRelink(_ snapshot: FleetRosterSnapshot, to node: FleetNode, timeoutSeconds: TimeInterval = 3.0) async throws -> Bool {
        let conn = try await connect(host: node.hostAddress, port: node.port, timeoutSeconds: timeoutSeconds,
                                     expectedPublicKey: node.publicKeyBase64)
        defer { conn.cancel() }
        let msg = OpsDeckWireMessage(
            kind: .relinkRequest,
            nodeID: identity.nodeID,
            tlsFingerprint: identity.tlsFingerprint,
            publicKeyBase64: identity.publicKeyBase64
        )
        try await sendFramed(msg, over: conn)
        let challenge = try await receiveFramed(over: conn, timeoutSeconds: timeoutSeconds)
        guard challenge.kind == .relinkChallenge, let nonce = challenge.nonce, !nonce.isEmpty,
              challenge.tlsFingerprint == node.tlsFingerprint || node.tlsFingerprint.isEmpty else { return false }
        let signed = try identity.sign(RelinkStatement(
            senderFingerprint: identity.tlsFingerprint,
            receiverFingerprint: challenge.tlsFingerprint,
            nonce: nonce
        ))
        let confirm = OpsDeckWireMessage(
            kind: .relinkConfirm,
            nodeID: identity.nodeID,
            tlsFingerprint: identity.tlsFingerprint,
            publicKeyBase64: identity.publicKeyBase64,
            signedRelink: signed
        )
        try await sendFramed(confirm, over: conn)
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

    /// Waits until the TLS handshake finished. False when it failed or timed out.
    private func awaitReady(_ conn: NWConnection, timeoutSeconds: TimeInterval) async -> Bool {
        (try? await withCheckedThrowingContinuation { cont in
            let gate = OnceContinuation<Bool>(cont)
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    gate.resume(.success(true))
                case .failed, .waiting, .cancelled:
                    gate.resume(.success(false))
                default:
                    break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                gate.resume(.success(false))
            }
        }) ?? false
    }

    private func handleIncomingConnection(_ conn: NWConnection) {
        Task { [weak self] in
            guard let self else { conn.cancel(); return }
            defer { conn.cancel() }
            // Implicit TLS: nothing is read or sent until the handshake has finished.
            guard await self.awaitReady(conn, timeoutSeconds: 8) else { return }
            do {
                // The client certificate must be bound to an Ed25519 key; the verify block already required that.
                guard let clientTLSKey = LinkTLS.peerBoundKey(conn) else { return }
                let first = try await self.receiveFramed(over: conn, timeoutSeconds: 8)
                switch first.kind {
                case .pairHello:
                    try await self.handlePairingServer(hello: first, over: conn, clientTLSKey: clientTLSKey)
                case .statusRequest:
                    // A status counts only when it is signed by the identity bound to the client's TLS certificate.
                    let statusBound = first.signedStatus.map { Data(base64Encoded: $0.signerPublicKeyBase64) == clientTLSKey } ?? false
                    if let status = first.signedStatus, statusBound, status.verify() {
                        self.onStatusReceived?(status)
                        // The status signature does not cover signerNodeID, so the claimed ID is only a lookup key.
                        // The controller accepts the kind only if the statement matches the stored identity of that linked Mac.
                        self.onPeerKindReceived?(status.signerNodeID, first.signedNodeKind)
                    }
                    let snap = self.telemetryProvider?() ?? NodeTelemetrySnapshot(ramTotalGB: self.localInfo.memoryTotalGB)
                    let signedStatus = try self.identity.sign(snap)
                    // The roster goes only to a Mac that proved, with its TLS certificate and its signed status,
                    // that it is the identity that signed the request.
                    let signedRoster = statusBound ? self.rosterProvider.flatMap { try? self.identity.sign($0()) } : nil
                    let resp = OpsDeckWireMessage(
                        kind: .statusResponse,
                        nodeID: self.identity.nodeID,
                        displayName: self.localInfo.displayName,
                        tlsFingerprint: self.identity.tlsFingerprint,
                        publicKeyBase64: self.identity.publicKeyBase64,
                        signedStatus: signedStatus,
                        signedRoster: signedRoster,
                        nodeKind: self.nodeKind.rawValue,
                        signedNodeKind: signedKindStatement()
                    )
                    try await self.sendFramed(resp, over: conn)
                case .rosterSync:
                    // A roster counts only with a valid signature. The controller also checks it against the stored identity
                    // of the linked Mac that signed it.
                    // The roster must be signed by the identity bound to the client's TLS certificate.
                    if let sr = first.signedRoster, Data(base64Encoded: sr.signerPublicKeyBase64) == clientTLSKey, sr.verify() {
                        self.onRosterReceived?(sr)
                    }
                    let ack = OpsDeckWireMessage(kind: .rosterAck, nodeID: self.identity.nodeID, tlsFingerprint: self.identity.tlsFingerprint)
                    try await self.sendFramed(ack, over: conn)
                case .unenrollNotice:
                    // The notice itself changes nothing. Answer with a fresh nonce and wait for a dedicated statement.
                    let nonce = PairingCodeAuth.generateNonce()
                    let challenge = OpsDeckWireMessage(
                        kind: .unenrollChallenge,
                        nodeID: self.identity.nodeID,
                        tlsFingerprint: self.identity.tlsFingerprint,
                        publicKeyBase64: self.identity.publicKeyBase64,
                        nonce: nonce
                    )
                    try await self.sendFramed(challenge, over: conn)
                    guard let confirm = try? await self.receiveFramed(over: conn, timeoutSeconds: 8),
                          confirm.kind == .unenrollConfirm,
                          let signed = confirm.signedUnenroll,
                          signed.verify(),
                          signed.payload.purpose == UnenrollStatement.expectedPurpose,
                          signed.payload.nonce == nonce,
                          signed.payload.senderFingerprint == signed.tlsFingerprint,
                          signed.payload.receiverFingerprint == self.identity.tlsFingerprint,
                          confirm.nodeID == signed.signerNodeID,
                          Data(base64Encoded: signed.signerPublicKeyBase64) == clientTLSKey else {
                        return
                    }
                    // The controller also checks the signature against the stored identity of the linked Mac.
                    self.onPeerUnenrolled?(signed)
                    let ack = OpsDeckWireMessage(kind: .rosterAck, nodeID: self.identity.nodeID, tlsFingerprint: self.identity.tlsFingerprint)
                    try? await self.sendFramed(ack, over: conn)
                case .relinkRequest:
                    // The request itself changes nothing. Answer with a fresh nonce and wait for a dedicated statement.
                    var accepted = false
                    let nonce = PairingCodeAuth.generateNonce()
                    let challenge = OpsDeckWireMessage(
                        kind: .relinkChallenge,
                        nodeID: self.identity.nodeID,
                        tlsFingerprint: self.identity.tlsFingerprint,
                        publicKeyBase64: self.identity.publicKeyBase64,
                        nonce: nonce
                    )
                    try await self.sendFramed(challenge, over: conn)
                    if let confirm = try? await self.receiveFramed(over: conn, timeoutSeconds: 8),
                       confirm.kind == .relinkConfirm,
                       let signed = confirm.signedRelink,
                       signed.verify(),
                       signed.payload.purpose == RelinkStatement.expectedPurpose,
                       signed.payload.nonce == nonce,
                       signed.payload.senderFingerprint == signed.tlsFingerprint,
                       signed.payload.receiverFingerprint == self.identity.tlsFingerprint,
                       confirm.nodeID == signed.signerNodeID,
                       Data(base64Encoded: signed.signerPublicKeyBase64) == clientTLSKey,
                       let handler = self.onRelinkRequested {
                        // The controller also checks the statement against the identity stored for the Mac that removed this one.
                        accepted = await handler(signed)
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

    private func handlePairingServer(hello: OpsDeckWireMessage, over conn: NWConnection, clientTLSKey: Data) async throws {
        // The client's TLS certificate must be bound to the Ed25519 identity it claims.
        guard let claimed = Data(base64Encoded: hello.publicKeyBase64), claimed == clientTLSKey else {
            let reject = OpsDeckWireMessage(kind: .pairRejected, nodeID: identity.nodeID, reason: "The TLS certificate is not bound to the client's identity key.")
            try? await sendFramed(reject, over: conn)
            return
        }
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

        // The client must prove it holds its key for this exchange, bound to the challenge nonce this server issued.
        guard NodeIdentity.verifyPairingBinding(verifyMsg.pairingBinding, publicKeyBase64: verifyMsg.publicKeyBase64, role: "client", nonce: nonce,
                                                clientFingerprint: verifyMsg.tlsFingerprint, serverFingerprint: identity.tlsFingerprint) else {
            let reject = OpsDeckWireMessage(kind: .pairRejected, nodeID: identity.nodeID, reason: "Pairing did not prove the client's identity key for this exchange.")
            try? await sendFramed(reject, over: conn)
            return
        }
        guard let verifiedKey = Data(base64Encoded: verifyMsg.publicKeyBase64), verifiedKey == clientTLSKey else {
            let reject = OpsDeckWireMessage(kind: .pairRejected, nodeID: identity.nodeID, reason: "The TLS certificate is not bound to the client's identity key.")
            try? await sendFramed(reject, over: conn)
            return
        }
        // The client must prove it holds the key for the identity it claims. A missing signature is rejected.
        guard let st = verifyMsg.signedStatus, st.verify(expectedFingerprint: verifyMsg.tlsFingerprint),
              !verifyMsg.publicKeyBase64.isEmpty, st.signerPublicKeyBase64 == verifyMsg.publicKeyBase64 else {
            let reject = OpsDeckWireMessage(kind: .pairRejected, nodeID: identity.nodeID, reason: "Pairing did not prove the client's identity key.")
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
            nodeKind: nodeKind.rawValue,
            signedNodeKind: signedKindStatement(),
            pairingBinding: identity.signPairingBinding(role: "server", nonce: nonce, clientFingerprint: verifyMsg.tlsFingerprint,
                                                        serverFingerprint: identity.tlsFingerprint)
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
        reportedPeer.runsHeadless = FleetNode.verifiedHeadless(from: verifyMsg.signedNodeKind, peerID: verifyMsg.nodeID, fingerprint: verifyMsg.tlsFingerprint)
        reportedPeer.kindVerified = reportedPeer.runsHeadless == nil ? nil : true
        onPeerPaired?(PairedPeerOutcome(
            node: reportedPeer,
            reportedNodeKind: verifyMsg.nodeKind,
            verifiedStatus: verifyMsg.signedStatus,
            verifiedRoster: verifyMsg.signedRoster,
            fleetPSK: fleetPSK
        ))
    }

    // MARK: - Framed TCP Helpers

    /// Opens a TLS connection. With expectedPublicKey, the peer's certificate must be bound to that Ed25519 key.
    private func connect(host: String, port: UInt16, timeoutSeconds: TimeInterval, expectedPublicKey: String? = nil) async throws -> NWConnection {
        let nwPort = NWEndpoint.Port(rawValue: port) ?? NWEndpoint.Port(integerLiteral: OpsDeckConstants.defaultPort)
        let params = LinkTLS.parameters(credential: try tlsCredentialOrThrow(), expectedPublicKey: expectedPublicKey, queue: queue)
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)

        return try await withCheckedThrowingContinuation { cont in
            let gate = OnceContinuation(cont)
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    gate.resume(.success(conn))
                case .failed(let err):
                    gate.resume(.failure(OpsDeckPairingError.connectionFailed(err.localizedDescription)))
                case .waiting(let err):
                    // A refused TLS handshake, such as a certificate that is not bound to the pinned key, leaves the
                    // connection waiting. It is not retried in plain form.
                    gate.resume(.failure(OpsDeckPairingError.connectionFailed(err.localizedDescription)))
                    conn.cancel()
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


/// Resolves one Bonjour service to its host name and port with Foundation's NetService, on the main run loop.
private final class BonjourServiceResolver: NSObject, NetServiceDelegate, @unchecked Sendable {
    private let service: NetService
    private let completion: (String?, UInt16?) -> Void
    private var finished = false

    init(domain: String, type: String, name: String, completion: @escaping (String?, UInt16?) -> Void) {
        self.service = NetService(domain: domain, type: type.hasSuffix(".") ? type : type + ".", name: name)
        self.completion = completion
        super.init()
    }

    func start() {
        service.delegate = self
        service.resolve(withTimeout: 5)
    }

    func cancel() {
        service.stop()
        service.delegate = nil
    }

    private func finish(host: String?, port: UInt16?) {
        guard !finished else { return }
        finished = true
        service.stop()
        service.delegate = nil
        completion(host, port)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        var host = sender.hostName
        if let h = host, h.hasSuffix(".") { host = String(h.dropLast()) }
        let port = sender.port > 0 && sender.port <= Int(UInt16.max) ? UInt16(sender.port) : nil
        finish(host: host, port: port)
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        finish(host: nil, port: nil)
    }
}
