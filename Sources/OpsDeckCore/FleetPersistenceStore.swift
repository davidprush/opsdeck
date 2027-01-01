import Foundation
import CryptoKit

public struct PersistedIdentityRecord: Codable, Equatable, Sendable {
    public var nodeID: String
    public var privateKeyBase64: String

    public init(nodeID: String, privateKeyBase64: String) {
        self.nodeID = nodeID
        self.privateKeyBase64 = privateKeyBase64
    }
}

public struct PersistedPeerRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var displayName: String
    public var customLabel: String?
    public var chipName: String
    public var coreSummary: String
    public var hardwareSummary: String
    public var memoryTotalGB: Double
    public var hostAddress: String
    public var alternateAddresses: [String]?
    public var addressOrderLocked: Bool?
    public var nameAliases: [String]?
    public var reportedName: String?
    public var port: UInt16
    public var linkType: LinkType
    public var linkDetail: String
    public var tlsFingerprint: String
    public var publicKeyBase64: String
    public var fleetPSK: String
    public var lastSeen: Date
    /// Last reported headless state of this Mac. Optional, so state saved by an earlier build still loads.
    public var runsHeadless: Bool?
    /// True only when runsHeadless came from a signed node-kind statement. Absent in state saved by 3c53d69,
    /// whose saved kind was unsigned, so that saved kind is not restored.
    public var kindVerified: Bool?

    public init(
        id: String,
        displayName: String,
        customLabel: String? = nil,
        chipName: String,
        coreSummary: String = "",
        hardwareSummary: String = "",
        memoryTotalGB: Double,
        hostAddress: String,
        alternateAddresses: [String]? = nil,
        addressOrderLocked: Bool? = nil,
        nameAliases: [String]? = nil,
        reportedName: String? = nil,
        port: UInt16,
        linkType: LinkType,
        linkDetail: String = "",
        tlsFingerprint: String,
        publicKeyBase64: String,
        fleetPSK: String,
        lastSeen: Date = Date(),
        runsHeadless: Bool? = nil,
        kindVerified: Bool? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.customLabel = customLabel
        self.chipName = chipName
        self.coreSummary = coreSummary
        self.hardwareSummary = hardwareSummary
        self.memoryTotalGB = memoryTotalGB
        self.hostAddress = hostAddress
        self.alternateAddresses = alternateAddresses
        self.addressOrderLocked = addressOrderLocked
        self.nameAliases = nameAliases
        self.reportedName = reportedName
        self.port = port
        self.linkType = linkType
        self.linkDetail = linkDetail
        self.tlsFingerprint = tlsFingerprint
        self.publicKeyBase64 = publicKeyBase64
        self.fleetPSK = fleetPSK
        self.lastSeen = lastSeen
        self.runsHeadless = runsHeadless
        self.kindVerified = kindVerified
    }

    public init(node: FleetNode, fleetPSK: String) {
        self.id = node.id
        self.displayName = node.displayName
        self.customLabel = node.customLabel
        self.chipName = node.chipName
        self.coreSummary = node.coreSummary
        self.hardwareSummary = node.hardwareSummary
        self.memoryTotalGB = node.memoryTotalGB
        self.hostAddress = node.hostAddress
        self.alternateAddresses = node.alternateAddresses.isEmpty ? nil : node.alternateAddresses
        self.addressOrderLocked = node.addressOrderLocked
        self.nameAliases = node.nameAliases
        self.reportedName = node.reportedName
        self.port = node.port
        self.linkType = node.linkType
        self.linkDetail = node.linkDetail
        self.tlsFingerprint = node.tlsFingerprint
        self.publicKeyBase64 = node.publicKeyBase64
        self.fleetPSK = fleetPSK
        self.lastSeen = node.lastSeen
        self.runsHeadless = node.runsHeadless
        self.kindVerified = node.kindVerified
    }

    public func toOfflineFleetNode() -> FleetNode {
        toFleetNode(reachability: .unavailable, consecutiveMisses: OpsDeckConstants.missThresholdForOffline)
    }

    public func toCheckingFleetNode() -> FleetNode {
        toFleetNode(reachability: .checking, consecutiveMisses: 0)
    }

    private func toFleetNode(reachability: NodeReachability, consecutiveMisses: Int) -> FleetNode {
        FleetNode(
            id: id,
            displayName: displayName,
            customLabel: customLabel,
            chipName: chipName,
            coreSummary: coreSummary,
            hardwareSummary: hardwareSummary,
            memoryTotalGB: memoryTotalGB,
            hostAddress: hostAddress,
            alternateAddresses: alternateAddresses ?? [],
            addressOrderLocked: addressOrderLocked,
            nameAliases: nameAliases,
            reportedName: reportedName,
            port: port,
            linkType: linkDetail == "via Tailscale" ? .tailscale : linkType,
            linkDetail: linkDetail,
            linkRTTMs: 0,
            tlsFingerprint: tlsFingerprint,
            publicKeyBase64: publicKeyBase64,
            isLocal: false,
            reachability: reachability,
            consecutiveMisses: consecutiveMisses,
            lastSeen: lastSeen,
            telemetry: NodeTelemetrySnapshot(ramTotalGB: memoryTotalGB),
            runsHeadless: kindVerified == true ? runsHeadless : nil,
            kindVerified: kindVerified == true ? true : nil
        )
    }
}

public struct PersistedRoleRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var roleClassRaw: String
    public var notes: String

    public init(id: String, name: String, roleClassRaw: String, notes: String = "") {
        self.id = id
        self.name = name
        self.roleClassRaw = roleClassRaw
        self.notes = notes
    }
}

/// One undo step. removedPeer is set when the step removed a Mac.
public struct PersistedUndoRecord: Codable, Equatable, Sendable {
    public var id: UUID
    public var summary: String
    public var timestamp: Date
    public var previousRoles: [PersistedRoleRecord]
    public var previousAssignments: [String: [String]]
    public var removedPeer: PersistedPeerRecord?

    public init(
        id: UUID,
        summary: String,
        timestamp: Date,
        previousRoles: [PersistedRoleRecord],
        previousAssignments: [String: [String]],
        removedPeer: PersistedPeerRecord? = nil
    ) {
        self.id = id
        self.summary = summary
        self.timestamp = timestamp
        self.previousRoles = previousRoles
        self.previousAssignments = previousAssignments
        self.removedPeer = removedPeer
    }
}

public struct PersistedFleetState: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var identity: PersistedIdentityRecord?
    public var localCustomLabel: String?
    public var fleetPSK: String
    public var fleetEpoch: UInt64
    public var peers: [PersistedPeerRecord]
    public var unenrolledPeerIDs: [String]
    public var roles: [PersistedRoleRecord]
    public var roleAssignments: [String: [String]]
    public var themeModeRaw: String
    public var showHiveDeckTile: Bool
    // Optional, so that a state file from an earlier build still loads.
    public var pairingCode: String?
    public var undo: [PersistedUndoRecord]?
    /// Macs that removed this Mac. Each one can undo that with its paired identity.
    public var removedByPeers: [PersistedPeerRecord]?
    /// Restored Macs that have not confirmed the link again.
    public var pendingRelinkIDs: [String]?
    /// For each Mac that joined by pairing: the Macs that were already linked here when it joined.
    /// Its later rosters cannot remove, rename or restore those Macs, or change the roles they hold.
    public var pairedProtectedIDs: [String: [String]]?
    /// Set once the one-time move of a saved HUDdy or HUDdy Slate look to System has been done.
    public var themeSystemMoved: Bool?
    /// Opt-in flag allowing authenticated remote peers to send Terminate/Kill process actions. Defaults to false (read-only).
    public var allowRemoteProcessControl: Bool?

    public init(
        schemaVersion: Int = 1,
        identity: PersistedIdentityRecord? = nil,
        localCustomLabel: String? = nil,
        fleetPSK: String = PairingCodeAuth.generateFleetPSK(),
        fleetEpoch: UInt64 = 1,
        peers: [PersistedPeerRecord] = [],
        unenrolledPeerIDs: [String] = [],
        roles: [PersistedRoleRecord] = [],
        roleAssignments: [String: [String]] = [:],
        themeModeRaw: String = "SYSTEM",
        showHiveDeckTile: Bool = true
    ) {
        self.schemaVersion = schemaVersion
        self.identity = identity
        self.localCustomLabel = localCustomLabel
        self.fleetPSK = fleetPSK
        self.fleetEpoch = fleetEpoch
        self.peers = peers
        self.unenrolledPeerIDs = unenrolledPeerIDs
        self.roles = roles
        self.roleAssignments = roleAssignments
        self.themeModeRaw = themeModeRaw
        self.showHiveDeckTile = showHiveDeckTile
    }

    /// Runs on the first launch after System became the default look: a saved HUDdy or HUDdy Slate becomes System.
    /// It runs once, so a later choice of HUDdy or HUDdy Slate stays.
    public mutating func moveSavedThemeToSystemOnce() {
        guard themeSystemMoved != true else { return }
        if themeModeRaw == "SLATE" || themeModeRaw == "HUDdy" { themeModeRaw = "SYSTEM" }
        themeSystemMoved = true
    }
}

/// The saved file exists but cannot be read, so nothing is written over it.
public struct UnreadableStateError: LocalizedError {
    public var errorDescription: String? {
        "The saved OpsDeck file could not be read, so it was left unchanged and this change was not saved."
    }
}

public final class FleetPersistenceStore: @unchecked Sendable {
    public let fileURL: URL
    private let lock = NSLock()
    /// Holds the state for this session when the saved file exists but cannot be read. The file is then never written.
    private var unsavedState: PersistedFleetState?

    public var directoryURL: URL { fileURL.deletingLastPathComponent() }

    public init(directoryURL: URL? = nil, fileName: String = "fleet-state.json") {
        if let dir = directoryURL {
            self.fileURL = dir.appendingPathComponent(fileName)
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.fileURL = appSupport.appendingPathComponent("OpsDeck", isDirectory: true).appendingPathComponent(fileName)
        }
    }

    public func load() -> PersistedFleetState {
        lock.lock()
        defer { lock.unlock() }
        if let unsavedState { return unsavedState }
        if let saved = readSaved() { return saved }
        let state = PersistedFleetState()
        unsavedState = state
        return state
    }

    /// A missing file gives the defaults. Nil when the file exists but cannot be read.
    private func readSaved() -> PersistedFleetState? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return PersistedFleetState() }
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(PersistedFleetState.self, from: data)
    }

    public func save(_ state: PersistedFleetState) throws {
        lock.lock()
        defer { lock.unlock() }
        guard unsavedState == nil, readSaved() != nil else {
            unsavedState = state
            throw UnreadableStateError()
        }
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(state)
        let tmpURL = dir.appendingPathComponent(".\(fileURL.lastPathComponent).tmp.\(UUID().uuidString)")
        try data.write(to: tmpURL, options: .atomic)
        // The file holds this Mac's private key and pairing code.
        let ownerOnly: [FileAttributeKey: Any] = [.posixPermissions: 0o600]
        try FileManager.default.setAttributes(ownerOnly, ofItemAtPath: tmpURL.path)
        if FileManager.default.fileExists(atPath: fileURL.path) {
            _ = try FileManager.default.replaceItemAt(fileURL, withItemAt: tmpURL)
        } else {
            try FileManager.default.moveItem(at: tmpURL, to: fileURL)
        }
        try FileManager.default.setAttributes(ownerOnly, ofItemAtPath: fileURL.path)
    }

    public func loadOrCreateIdentity() -> NodeIdentity {
        var state = load()
        if let rec = state.identity,
           let raw = Data(base64Encoded: rec.privateKeyBase64),
           let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) {
            return NodeIdentity(nodeID: rec.nodeID, signer: key)
        }
        let fresh = NodeIdentity()
        state.identity = PersistedIdentityRecord(
            nodeID: fresh.nodeID,
            privateKeyBase64: fresh.signer.rawRepresentation.base64EncodedString()
        )
        try? save(state)
        return fresh
    }

    /// The saved code, so a code read before a restart still works after it.
    public func loadOrCreatePairingCode() -> String {
        if let saved = load().pairingCode, PairingCodeAuth.isValidSixDigitCode(saved) {
            return saved
        }
        let fresh = PairingCodeAuth.generateSixDigitCode()
        try? savePairingCode(fresh)
        return fresh
    }

    public func savePairingCode(_ code: String) throws {
        var state = load()
        state.pairingCode = code
        try save(state)
    }

    /// Resets remote peers, roles, and assignments while strictly preserving the local node identity invariant.
    public func resetLocalFleet() throws -> PersistedFleetState {
        var state = load()
        let preservedIdentity = state.identity
        let preservedTheme = state.themeModeRaw
        let preservedTile = state.showHiveDeckTile
        let preservedCode = state.pairingCode
        let preservedThemeMove = state.themeSystemMoved
        state = PersistedFleetState(
            schemaVersion: 1,
            identity: preservedIdentity,
            localCustomLabel: nil,
            fleetPSK: PairingCodeAuth.generateFleetPSK(),
            fleetEpoch: 1,
            peers: [],
            unenrolledPeerIDs: [],
            roles: [],
            roleAssignments: [:],
            themeModeRaw: preservedTheme,
            showHiveDeckTile: preservedTile
        )
        state.pairingCode = preservedCode
        state.themeSystemMoved = preservedThemeMove
        try save(state)
        return state
    }
}
