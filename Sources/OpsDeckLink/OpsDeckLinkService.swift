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
        /// Protocol v2: on-demand detailed telemetry (active only while System Inspector is open).
        case detailTelemetryRequest
        case detailTelemetryResponse
        /// Protocol v2: signed process action (local or explicitly opted-in remote).
        case processActionRequest
        case processActionResponse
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
    /// Protocol v2: signed detailed telemetry snapshot.
    public var signedDetailTelemetry: SignedStatusEnvelope<NodeDetailTelemetrySnapshot>?
    /// Protocol v2: signed process control request.
    public var signedProcessAction: SignedStatusEnvelope<ProcessActionRequest>?
    /// Protocol v2: process control response.
    public var processActionResponse: ProcessActionResponse?
    /// This Mac's own Tailscale IPv4 addresses and MagicDNS name. Older builds ignore the field.
    public var advertisedAddresses: [String]?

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
        signedRelink: SignedStatusEnvelope<RelinkStatement>? = nil,
        signedDetailTelemetry: SignedStatusEnvelope<NodeDetailTelemetrySnapshot>? = nil,
        signedProcessAction: SignedStatusEnvelope<ProcessActionRequest>? = nil,
        processActionResponse: ProcessActionResponse? = nil,
        advertisedAddresses: [String]? = nil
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
        self.signedDetailTelemetry = signedDetailTelemetry
        self.signedProcessAction = signedProcessAction
        self.processActionResponse = processActionResponse
        self.advertisedAddresses = advertisedAddresses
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
    public var detailTelemetryProvider: (@Sendable () -> NodeDetailTelemetrySnapshot)?
    /// Base64 Ed25519 public keys of Macs already enrolled in this fleet. Used when a paired peer's fleetPSK is stale.
    public var knownPeerPublicKeysProvider: (@Sendable () -> Set<String>)?
    public var onProcessActionRequested: (@Sendable (SignedStatusEnvelope<ProcessActionRequest>) async -> ProcessActionResponse)?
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
    private var stickyEndpoints: [String: (host: String, port: UInt16)] = [:]
    private var resolvedNodeIDs: [String: String] = [:]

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

    static var usesLoopbackListenerForTesting: Bool {
        let info = ProcessInfo.processInfo
        if info.environment["OPSDECK_TEST_LOOPBACK"] == "1" { return true }
        let executable = info.arguments.first.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
        return ["swiftpm-testing-helper", "swiftpm-xctest-helper", "xctest"].contains(executable)
    }

    public func start(enableBonjour originalEnableBonjour: Bool = true) throws {
        let enableBonjour = originalEnableBonjour && !Self.usesLoopbackListenerForTesting
        stop()
        // Implicit TLS: the handshake starts as soon as the TCP connection opens. There is no plain mode.
        let params = LinkTLS.parameters(credential: try tlsCredentialOrThrow(), expectedPublicKey: nil, queue: queue)
        let nwPort = NWEndpoint.Port(rawValue: listeningPort) ?? NWEndpoint.Port(integerLiteral: OpsDeckConstants.defaultPort)
        let listener: NWListener
        if Self.usesLoopbackListenerForTesting {
            // Tests communicate on this Mac only and must not expose a listener to the network.
            params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)
            listener = try NWListener(using: params)
        } else {
            listener = try NWListener(using: params, on: nwPort)
        }

        if enableBonjour {
            var txt = NWTXTRecord()
            txt["node"] = identity.nodeID
            listener.service = NWListener.Service(
                name: localInfo.displayName,
                type: OpsDeckConstants.bonjourServiceType,
                txtRecord: txt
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
            var advertisedIDs: [String: String] = [:]
            for result in results {
                if case .service(let name, let type, let domain, _) = result.endpoint {
                    // This Mac's own advertisement is left out after resolving, by host and port,
                    // because Bonjour may have renamed either instance.
                    seen[name] = (name, type, domain)
                    if case .bonjour(let txt) = result.metadata, let nodeID = txt["node"], !nodeID.isEmpty {
                        advertisedIDs[name] = nodeID
                    }
                }
            }
            self.stateLock.lock()
            for (name, nodeID) in advertisedIDs {
                self.resolvedNodeIDs[name] = nodeID
            }
            self.browsedServices = seen
            // Forget services that went away.
            for gone in self.resolvedServices.keys where seen[gone] == nil {
                self.resolvedServices[gone] = nil
            }
            for gone in self.resolvedNodeIDs.keys where seen[gone] == nil {
                self.resolvedNodeIDs[gone] = nil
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
    /// host name (for example "Mini-Headless (2)" when two nodes run on one Mac) and says nothing about the port.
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
            // This Mac's own advertisement. Bonjour renames it (for example "Mini-Headless (2)") when another
            // node on this Mac already registered the same name, so the instance name alone does not identify it.
            if resolved.port == listeningPort, Self.isThisMacHost(resolved.host, localName: localInfo.displayName) { continue }
            next[name] = DiscoveredPeer(
                id: name,
                displayName: name,
                host: resolved.host,
                port: resolved.port,
                linkType: InterfaceClassifier.isLoopbackAddress(resolved.host) ? .loopback : InterfaceClassifier.preferredLinkType()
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

        let detectedLink: LinkType = Self.linkType(for: conn, host: cleanHost)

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
    public func rememberStickyEndpoint(nodeID: String, host: String, port: UInt16) {
        let clean = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, port > 0 else { return }
        stateLock.withLock { stickyEndpoints[nodeID] = (clean, port) }
    }

    /// Bonjour instance names keyed by the stable node ID advertised in TXT.
    public func advertisedNodeNames() -> [String: String] {
        stateLock.withLock {
            var names: [String: String] = [:]
            for (serviceName, nodeID) in resolvedNodeIDs where !nodeID.isEmpty {
                names[nodeID] = serviceName
            }
            return names
        }
    }

    public func stickyEndpoint(for nodeID: String) -> (host: String, port: UInt16)? {
        stateLock.withLock { stickyEndpoints[nodeID] }
    }

    public func candidateEndpoints(for node: FleetNode) -> [(host: String, port: UInt16)] {
        candidateEndpoints(for: node, localSubnets: nil)
    }

    func candidateEndpoints(for node: FleetNode, localSubnets: [LocalLANSubnet]?) -> [(host: String, port: UInt16)] {
        var result: [(host: String, port: UInt16)] = []
        var seen = Set<String>()

        func appendCandidate(_ rawHost: String, port: UInt16) {
            let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !host.isEmpty, port > 0 else { return }
            let key = "\(host.lowercased()):\(port)"
            if seen.insert(key).inserted {
                result.append((host, port))
            }
        }

        let configured = PeerAddressing.orderedUnique([node.hostAddress] + node.alternateAddresses)
        let locked = node.addressOrderLocked == true

        // Sticky is a runtime preference only. It does not rewrite a user-configured order.
        if let sticky = stateLock.withLock({ stickyEndpoints[node.id] }), sticky.port == node.port {
            if !locked || configured.contains(where: { $0.caseInsensitiveCompare(sticky.host) == .orderedSame }) {
                appendCandidate(sticky.host, port: sticky.port)
            }
        }

        if locked {
            for address in configured {
                appendCandidate(address, port: node.port)
            }
        } else {
            appendCandidate(node.hostAddress, port: node.port)
            let hasLiveTB = InterfaceClassifier.activeNonLoopbackLinkTypes().contains(.thunderbolt)
            let preferTailscale = InterfaceClassifier.prefersTailscaleAlternates(
                for: node, subnets: localSubnets ?? InterfaceClassifier.currentLANSubnets()
            )
            func addressRank(_ addr: String) -> Int {
                let lower = addr.lowercased()
                if lower.hasPrefix("169.254.") { return hasLiveTB ? 0 : 4 }
                if PeerAddressing.isTailscaleAddress(addr) { return preferTailscale ? 1 : 2 }
                if lower.hasSuffix(".local") { return 3 }
                return preferTailscale ? 2 : 1
            }
            let sortedAlternates = node.alternateAddresses
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .sorted { addressRank($0) < addressRank($1) }
            for alt in sortedAlternates {
                appendCandidate(alt, port: node.port)
            }
        }

        let primaryIsLoopback = InterfaceClassifier.isLoopbackAddress(node.hostAddress)

        // Bonjour: stable node ID first, then current names and retained aliases.
        let nameTargets = Set(
            ([node.displayName, node.effectiveName] + (node.nameAliases ?? []))
                .map { Self.normalizedBonjourName($0) }
                .filter { !$0.isEmpty }
        )
        let bonjourMatches: [(host: String, port: UInt16)] = stateLock.withLock {
            let byID = resolvedServices.compactMap { name, ep -> (host: String, port: UInt16)? in
                guard let advertised = resolvedNodeIDs[name], advertised == node.id else { return nil }
                return (ep.host, ep.port)
            }
            let byName = resolvedServices.compactMap { name, ep -> (host: String, port: UInt16)? in
                if let advertised = resolvedNodeIDs[name], !advertised.isEmpty, advertised != node.id {
                    return nil
                }
                let norm = Self.normalizedBonjourName(name)
                return nameTargets.contains(norm) ? (ep.host, ep.port) : nil
            }
            return byID + byName
        }
        for ep in bonjourMatches where (primaryIsLoopback || !InterfaceClassifier.isLoopbackAddress(ep.host)) {
            appendCandidate(ep.host, port: ep.port)
        }

        if !locked, !primaryIsLoopback, let mdns = Self.synthesizedLocalHost(from: node.displayName) {
            appendCandidate(mdns, port: node.port)
        }

        return Self.cappedCandidates(result, limit: 12)
    }

    /// Keeps a Tailscale candidate even when the list is longer than the cap.
    static func cappedCandidates(_ candidates: [(host: String, port: UInt16)], limit: Int) -> [(host: String, port: UInt16)] {
        guard candidates.count > limit else { return candidates }
        var kept = Array(candidates.prefix(limit))
        let tailscale = candidates.filter { PeerAddressing.isTailscaleAddress($0.host) }
        for endpoint in tailscale where !kept.contains(where: { $0.host.caseInsensitiveCompare(endpoint.host) == .orderedSame && $0.port == endpoint.port }) {
            if let drop = kept.lastIndex(where: { !PeerAddressing.isTailscaleAddress($0.host) }) {
                kept[drop] = endpoint
            } else if kept.count < limit + 1 {
                kept.append(endpoint)
            }
        }
        return kept
    }

    private static func normalizedBonjourName(_ name: String) -> String {
        var s = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let range = s.range(of: #" \(\d+\)$"#, options: .regularExpression) {
            s.removeSubrange(range)
        }
        if s.hasSuffix(".local") {
            s.removeLast(".local".count)
        }
        return s.replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func synthesizedLocalHost(from displayName: String) -> String? {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased().hasSuffix(".local") { return trimmed }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        let slug = trimmed
            .replacingOccurrences(of: " ", with: "-")
            .unicodeScalars
            .filter { allowed.contains($0) }
            .map(String.init)
            .joined()
        guard !slug.isEmpty else { return nil }
        return "\(slug).local"
    }

    private func connectWithFallback(
        to node: FleetNode,
        timeoutSeconds: TimeInterval
    ) async throws -> (conn: NWConnection, host: String, port: UInt16) {
        let candidates = candidateEndpoints(for: node)
        guard !candidates.isEmpty else {
            throw OpsDeckPairingError.invalidHostOrPort
        }
        var lastError: Error = OpsDeckPairingError.timeout
        for (index, candidate) in candidates.enumerated() {
            let budget: TimeInterval
            if index == 0 {
                budget = candidates.count > 1 ? min(timeoutSeconds, 2.0) : timeoutSeconds
            } else {
                budget = min(timeoutSeconds, 1.5)
            }
            do {
                let conn = try await connect(
                    host: candidate.host,
                    port: candidate.port,
                    timeoutSeconds: budget,
                    expectedPublicKey: node.publicKeyBase64
                )
                stateLock.withLock {
                    stickyEndpoints[node.id] = (candidate.host, candidate.port)
                }
                return (conn, candidate.host, candidate.port)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    public func probePeerStatus(
        node: FleetNode,
        localStatus: NodeTelemetrySnapshot? = nil,
        timeoutSeconds: TimeInterval = 3.0
    ) async throws -> (telemetry: NodeTelemetrySnapshot, rttMs: Double, roster: SignedStatusEnvelope<FleetRosterSnapshot>?, verifiedHeadless: Bool?, linkType: LinkType, resolvedHost: String, resolvedPort: UInt16, reportedName: String, reportedNodeID: String, reportedPublicKey: String, reportedFingerprint: String, advertisedAddresses: [String]) {
        let start = Date()
        let connected = try await connectWithFallback(to: node, timeoutSeconds: timeoutSeconds)
        let conn = connected.conn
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
        let liveLink = Self.linkType(for: conn, host: connected.host)
        return (env.payload, rtt, resp.signedRoster, verified, liveLink, connected.host, connected.port, resp.displayName, resp.nodeID, resp.publicKeyBase64, resp.tlsFingerprint, resp.advertisedAddresses ?? [])
    }

    /// Protocol v2: On-demand detailed telemetry for an open System Inspector.
    /// Gracefully detects v1 peers that do not implement detailTelemetryRequest.
    public func requestDetailTelemetry(
        from node: FleetNode,
        timeoutSeconds: TimeInterval = 3.0
    ) async -> DetailTelemetryFetchResult {
        do {
            let connected = try await connectWithFallback(to: node, timeoutSeconds: timeoutSeconds)
            let conn = connected.conn
            defer { conn.cancel() }

            let req = OpsDeckWireMessage(
                kind: .detailTelemetryRequest,
                nodeID: identity.nodeID,
                tlsFingerprint: identity.tlsFingerprint,
                publicKeyBase64: identity.publicKeyBase64,
                fleetPSK: fleetPSK
            )
            try await sendFramed(req, over: conn)
            let resp = try await receiveFramed(over: conn, timeoutSeconds: timeoutSeconds)
            if resp.kind == .detailTelemetryResponse, let env = resp.signedDetailTelemetry {
                guard env.verify(expectedFingerprint: node.tlsFingerprint) else {
                    return .unavailable("Detailed telemetry signature verification failed.")
                }
                return .snapshot(env.payload)
            }
            if resp.kind == .pairRejected {
                return .unavailable(resp.reason ?? "Detailed telemetry rejected by \(node.effectiveName).")
            }
            return .unsupportedPeer("Update \(node.effectiveName) to OpsDeck 2.0.0 for live System Inspector.")
        } catch let err as OpsDeckPairingError {
            switch err {
            case .timeout:
                return .unavailable("Timed out waiting for detailed telemetry from \(node.effectiveName).")
            case .connectionFailed(let msg):
                // A v1 peer that closes without answering sends no length header at all.
                // A close or read error after the header has started is a transfer failure, not an old peer.
                if msg == "Unexpected EOF before frame" {
                    return .unsupportedPeer("Update \(node.effectiveName) to OpsDeck 2.0.0 for live System Inspector.")
                }
                return .unavailable(msg)
            default:
                return .unavailable(err.localizedDescription)
            }
        } catch {
            return .unavailable(error.localizedDescription)
        }
    }

    /// Protocol v2: Send a signed process Terminate/Kill action to an explicitly opted-in remote peer.
    public func sendProcessAction(
        _ request: ProcessActionRequest,
        to node: FleetNode,
        timeoutSeconds: TimeInterval = 3.0
    ) async throws -> ProcessActionResponse {
        let connected = try await connectWithFallback(to: node, timeoutSeconds: timeoutSeconds)
        let conn = connected.conn
        defer { conn.cancel() }

        let signed = try identity.sign(request)
        let msg = OpsDeckWireMessage(
            kind: .processActionRequest,
            nodeID: identity.nodeID,
            tlsFingerprint: identity.tlsFingerprint,
            publicKeyBase64: identity.publicKeyBase64,
            fleetPSK: fleetPSK,
            signedProcessAction: signed
        )
        try await sendFramed(msg, over: conn)
        let resp = try await receiveFramed(over: conn, timeoutSeconds: timeoutSeconds)
        guard resp.kind == .processActionResponse, let outcome = resp.processActionResponse else {
            return ProcessActionResponse(pid: request.pid, accepted: false, reason: "Peer does not support remote process actions.")
        }
        return outcome
    }

    public func syncRoster(_ snapshot: FleetRosterSnapshot, to node: FleetNode, timeoutSeconds: TimeInterval = 3.0) async throws {
        let conn = try await connectWithFallback(to: node, timeoutSeconds: timeoutSeconds).conn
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
        guard let conn = (try? await connectWithFallback(to: target, timeoutSeconds: timeoutSeconds))?.conn else {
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
        let conn = try await connectWithFallback(to: node, timeoutSeconds: timeoutSeconds).conn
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
    public static func localNodeName(port: UInt16, timeoutSeconds: TimeInterval = 0.8) async -> String? {
        let capped = max(0.2, min(timeoutSeconds, 1.0))
        let half = capped * 0.5
        let probe = OpsDeckLinkService(identity: NodeIdentity(), pairingCode: "")
        guard let conn = try? await probe.connect(host: "127.0.0.1", port: port, timeoutSeconds: half) else { return nil }
        defer { conn.cancel() }
        let request = OpsDeckWireMessage(kind: .statusRequest, nodeID: probe.identity.nodeID)
        guard (try? await probe.sendFramed(request, over: conn)) != nil,
              let reply = try? await probe.receiveFramed(over: conn, timeoutSeconds: half),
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
                if gate.resume(.success(false)) {
                    conn.cancel()
                }
            }
        }) ?? false
    }

    private func handleIncomingConnection(_ conn: NWConnection) {
        Task { [weak self] in
            guard let self else { conn.cancel(); return }
            defer { self.closeGracefully(conn) }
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
                        signedNodeKind: signedKindStatement(),
                        advertisedAddresses: LocalTailscaleAdvertisement.addresses()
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
                case .detailTelemetryRequest:
                    let allowed = self.authorizesFleetRequest(fleetPSK: first.fleetPSK, clientTLSKey: clientTLSKey)
                    guard allowed, let snapshot = self.detailTelemetryProvider?() else {
                        let rej = OpsDeckWireMessage(
                            kind: .pairRejected,
                            nodeID: self.identity.nodeID,
                            reason: "Detailed telemetry unavailable"
                        )
                        try? await self.sendFramed(rej, over: conn)
                        return
                    }
                    let signed = try self.identity.sign(snapshot)
                    let resp = OpsDeckWireMessage(
                        kind: .detailTelemetryResponse,
                        nodeID: self.identity.nodeID,
                        displayName: self.localInfo.displayName,
                        tlsFingerprint: self.identity.tlsFingerprint,
                        publicKeyBase64: self.identity.publicKeyBase64,
                        signedDetailTelemetry: signed
                    )
                    try await self.sendFramed(resp, over: conn)
                case .processActionRequest:
                    var response = ProcessActionResponse(pid: 0, accepted: false, reason: "Remote process control is disabled on this Mac.")
                    if let signed = first.signedProcessAction,
                       signed.verify(),
                       first.nodeID == signed.signerNodeID,
                       Data(base64Encoded: signed.signerPublicKeyBase64) == clientTLSKey,
                       self.authorizesFleetRequest(fleetPSK: first.fleetPSK, clientTLSKey: clientTLSKey),
                       let handler = self.onProcessActionRequested {
                        response = await handler(signed)
                    } else if let req = first.signedProcessAction?.payload {
                        response = ProcessActionResponse(pid: req.pid, accepted: false, reason: "Unauthorized or invalid process action signature.")
                    }
                    let reply = OpsDeckWireMessage(
                        kind: .processActionResponse,
                        nodeID: self.identity.nodeID,
                        tlsFingerprint: self.identity.tlsFingerprint,
                        publicKeyBase64: self.identity.publicKeyBase64,
                        processActionResponse: response
                    )
                    try? await self.sendFramed(reply, over: conn)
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
            linkType: Self.linkType(for: conn, host: remoteHost),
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

    static func linkType(for conn: NWConnection, host: String) -> LinkType {
        if InterfaceClassifier.isLoopbackAddress(host) || PeerAddressing.isTailscaleAddress(unscopedHost(host)) {
            return linkType(host: host, pathType: .unknown)
        }
        return linkType(host: host, pathType: InterfaceClassifier.classify(path: conn.currentPath))
    }

    /// Network may include the interface after "%", for example on a Tailscale address.
    private static func unscopedHost(_ host: String) -> String {
        host.split(separator: "%", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? host
    }

    /// The peer address decides Tailscale, because the system path can list the underlying LAN interface first.
    static func linkType(host: String, pathType: LinkType) -> LinkType {
        if InterfaceClassifier.isLoopbackAddress(host) {
            return .loopback
        }
        if PeerAddressing.isTailscaleAddress(unscopedHost(host)) {
            return .tailscale
        }
        return pathType == .unknown ? InterfaceClassifier.preferredLinkType() : pathType
    }

    // MARK: - Framed TCP Helpers

    /// Opens a TLS connection. With expectedPublicKey, the peer's certificate must be bound to that Ed25519 key.
    internal func connect(host: String, port: UInt16, timeoutSeconds: TimeInterval, expectedPublicKey: String? = nil) async throws -> NWConnection {
        let nwPort = NWEndpoint.Port(rawValue: port) ?? NWEndpoint.Port(integerLiteral: OpsDeckConstants.defaultPort)
        let params = LinkTLS.parameters(credential: try tlsCredentialOrThrow(), expectedPublicKey: expectedPublicKey, queue: queue)
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)

        return try await withCheckedThrowingContinuation { cont in
            let gate = OnceContinuation(cont)
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if !gate.resume(.success(conn)) {
                        conn.cancel()
                    }
                case .failed(let err):
                    gate.resume(.failure(OpsDeckPairingError.connectionFailed(err.localizedDescription)))
                    conn.cancel()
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
                if gate.resume(.failure(OpsDeckPairingError.timeout)) {
                    conn.cancel()
                }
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
        // 4 MB stays large enough for a full detail-telemetry payload and bounded against abuse.
        guard length > 0 && length <= 4_194_304 else {
            throw OpsDeckPairingError.connectionFailed("Invalid frame length \(length)")
        }
        let body: Data
        do {
            body = try await receiveExact(Int(length), over: conn, timeoutSeconds: timeoutSeconds)
        } catch let OpsDeckPairingError.connectionFailed(msg) where msg.hasPrefix("Unexpected EOF") {
            throw OpsDeckPairingError.connectionFailed("Unexpected EOF mid-frame")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(OpsDeckWireMessage.self, from: body)
    }

    /// Reads exactly `count` bytes, accumulating TLS records that arrive in chunks.
    /// One deadline covers every chunk.
    private func receiveExact(_ count: Int, over conn: NWConnection, timeoutSeconds: TimeInterval) async throws -> Data {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        var buffer = Data(capacity: count)
        while buffer.count < count {
            let remainingTime = deadline.timeIntervalSinceNow
            if remainingTime <= 0 {
                throw OpsDeckPairingError.timeout
            }
            let want = min(65536, count - buffer.count)
            let chunk = try await receiveChunk(maximumLength: want, over: conn, timeoutSeconds: max(0.05, remainingTime))
            let piece = chunk.data
            if chunk.isComplete || piece.isEmpty {
                if !piece.isEmpty { buffer.append(piece) }
                if buffer.count == count { return buffer }
                if buffer.isEmpty {
                    throw OpsDeckPairingError.connectionFailed("Unexpected EOF before frame")
                }
                throw OpsDeckPairingError.connectionFailed("Unexpected EOF mid-frame")
            }
            buffer.append(piece)
        }
        return buffer
    }

    private func receiveChunk(
        maximumLength: Int,
        over conn: NWConnection,
        timeoutSeconds: TimeInterval
    ) async throws -> (data: Data, isComplete: Bool) {
        try await withCheckedThrowingContinuation { cont in
            let gate = OnceContinuation(cont)
            conn.receive(minimumIncompleteLength: 1, maximumLength: max(1, maximumLength)) { data, _, isComplete, error in
                if let error {
                    gate.resume(.failure(OpsDeckPairingError.connectionFailed(error.localizedDescription)))
                } else {
                    gate.resume(.success((data ?? Data(), isComplete)))
                }
            }
            queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                gate.resume(.failure(OpsDeckPairingError.timeout))
            }
        }
    }

    /// Sends a TLS close_notify / TCP FIN, then waits briefly so a large multi-record response
    /// is not cut off by an immediate cancel on a fast link.

    /// A fleet request is allowed when the caller presents this node's fleetPSK, or when the
    /// authenticated TLS certificate is bound to an Ed25519 key already pinned for an enrolled peer.
    private func authorizesFleetRequest(fleetPSK callerPSK: String?, clientTLSKey: Data?) -> Bool {
        if let callerPSK, !callerPSK.isEmpty, callerPSK == fleetPSK {
            return true
        }
        guard let clientTLSKey, !clientTLSKey.isEmpty else { return false }
        let encoded = clientTLSKey.base64EncodedString()
        guard !encoded.isEmpty, let known = knownPeerPublicKeysProvider?() else { return false }
        return known.contains(encoded)
    }

    private func closeGracefully(_ conn: NWConnection) {
        conn.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [queue] _ in
            queue.asyncAfter(deadline: .now() + 0.35) {
                conn.cancel()
            }
        })
        queue.asyncAfter(deadline: .now() + 1.0) {
            conn.cancel()
        }
    }
}

private final class OnceContinuation<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    @discardableResult
    func resume(_ result: sending Result<T, Error>) -> Bool {
        let cont: CheckedContinuation<T, Error>? = lock.withLock {
            let c = continuation
            continuation = nil
            return c
        }
        guard let cont else { return false }
        cont.resume(with: result)
        return true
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
