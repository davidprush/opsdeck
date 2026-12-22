import Foundation
import OpsDeckCore
import OpsDeckRoles

public struct RosterMemberEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String { nodeID }
    public var nodeID: String
    public var displayName: String
    public var customLabel: String?
    public var chipName: String
    public var coreSummary: String
    public var hardwareSummary: String
    public var memoryTotalGB: Double
    public var hostAddress: String
    public var port: UInt16
    public var linkType: LinkType
    public var tlsFingerprint: String
    public var publicKeyBase64: String

    public init(
        nodeID: String,
        displayName: String,
        customLabel: String? = nil,
        chipName: String,
        coreSummary: String = "",
        hardwareSummary: String = "",
        memoryTotalGB: Double,
        hostAddress: String,
        port: UInt16,
        linkType: LinkType,
        tlsFingerprint: String,
        publicKeyBase64: String
    ) {
        self.nodeID = nodeID
        self.displayName = displayName
        self.customLabel = customLabel
        self.chipName = chipName
        self.coreSummary = coreSummary
        self.hardwareSummary = hardwareSummary
        self.memoryTotalGB = memoryTotalGB
        self.hostAddress = hostAddress
        self.port = port
        self.linkType = linkType
        self.tlsFingerprint = tlsFingerprint
        self.publicKeyBase64 = publicKeyBase64
    }

    public init(node: FleetNode) {
        self.nodeID = node.id
        self.displayName = node.displayName
        self.customLabel = node.customLabel
        self.chipName = node.chipName
        self.coreSummary = node.coreSummary
        self.hardwareSummary = node.hardwareSummary
        self.memoryTotalGB = node.memoryTotalGB
        self.hostAddress = node.hostAddress
        self.port = node.port
        self.linkType = node.linkType
        self.tlsFingerprint = node.tlsFingerprint
        self.publicKeyBase64 = node.publicKeyBase64
    }

    public func toOfflineFleetNode() -> FleetNode {
        FleetNode(
            id: nodeID,
            displayName: displayName,
            customLabel: customLabel,
            chipName: chipName,
            coreSummary: coreSummary,
            hardwareSummary: hardwareSummary,
            memoryTotalGB: memoryTotalGB,
            hostAddress: hostAddress,
            port: port,
            linkType: linkType,
            tlsFingerprint: tlsFingerprint,
            publicKeyBase64: publicKeyBase64,
            isLocal: false,
            reachability: .unavailable,
            consecutiveMisses: OpsDeckConstants.missThresholdForOffline,
            lastSeen: Date(),
            telemetry: NodeTelemetrySnapshot(ramTotalGB: memoryTotalGB)
        )
    }
}

public struct FleetRosterSnapshot: Codable, Equatable, Sendable {
    public var fleetEpoch: UInt64
    public var members: [RosterMemberEntry]
    public var unenrolledIDs: [String]
    public var rolePlan: RolePlanSnapshot
    public var updatedAt: Date

    public init(
        fleetEpoch: UInt64,
        members: [RosterMemberEntry],
        unenrolledIDs: [String] = [],
        rolePlan: RolePlanSnapshot = RolePlanSnapshot(),
        updatedAt: Date = Date()
    ) {
        self.fleetEpoch = fleetEpoch
        self.members = members
        self.unenrolledIDs = unenrolledIDs
        self.rolePlan = rolePlan
        self.updatedAt = updatedAt
    }
}

public struct RosterMergeResult: Equatable, Sendable {
    public let nodes: [FleetNode]
    public let unenrolledIDs: Set<String>
    public let rolePlan: RolePlanSnapshot
    public let fleetEpoch: UInt64
    public let inheritedNodeIDs: [String]
    public let removedNodeIDs: [String]
    public let didApplyRemotePlan: Bool

    public init(
        nodes: [FleetNode],
        unenrolledIDs: Set<String>,
        rolePlan: RolePlanSnapshot,
        fleetEpoch: UInt64,
        inheritedNodeIDs: [String],
        removedNodeIDs: [String],
        didApplyRemotePlan: Bool
    ) {
        self.nodes = nodes
        self.unenrolledIDs = unenrolledIDs
        self.rolePlan = rolePlan
        self.fleetEpoch = fleetEpoch
        self.inheritedNodeIDs = inheritedNodeIDs
        self.removedNodeIDs = removedNodeIDs
        self.didApplyRemotePlan = didApplyRemotePlan
    }
}

public enum FleetRosterCoordinator {
    /// Applies reachability hysteresis: requires 3 consecutive misses before marking a remote peer unavailable.
    /// Never changes fleetEpoch (flat epoch invariant) and never marks the local node unavailable.
    public static func recordProbeFailure(nodeID: String, in nodes: [FleetNode]) -> [FleetNode] {
        nodes.map { node in
            guard node.id == nodeID, !node.isLocal else { return node }
            var copy = node
            copy.consecutiveMisses += 1
            if copy.consecutiveMisses >= OpsDeckConstants.missThresholdForOffline {
                copy.reachability = .unavailable
            }
            return copy
        }
    }

    public static func recordProbeSuccess(
        nodeID: String,
        telemetry: NodeTelemetrySnapshot,
        rttMs: Double,
        in nodes: [FleetNode]
    ) -> [FleetNode] {
        nodes.map { node in
            guard node.id == nodeID else { return node }
            var copy = node
            copy.reachability = .online
            copy.consecutiveMisses = 0
            copy.lastSeen = Date()
            copy.linkRTTMs = rttMs
            copy.telemetry = telemetry
            return copy
        }
    }

    /// Merges a verified remote roster snapshot into local state:
    /// - Enforces local node invariant (never removes localNodeID)
    /// - Applies inherited fleet membership (brings in peers already linked to the remote Mac)
    /// - Respects clean unenroll tombstones; the roster with the higher epoch decides, so an undone removal stays undone
    /// - Keeps the address of a reachable Mac, and never adopts a loopback address (each Mac lists itself at 127.0.0.1)
    /// - Adopts newer rolePlan when remote.fleetEpoch > localEpoch
    public static func merge(
        remote: FleetRosterSnapshot,
        localNodeID: String,
        currentNodes: [FleetNode],
        currentUnenrolled: Set<String>,
        currentRolePlan: RolePlanSnapshot,
        currentEpoch: UInt64
    ) -> RosterMergeResult {
        // Local node can never be unenrolled from itself
        let currentIDs = Set(currentNodes.map(\.id))
        let remoteIDs = Set(remote.members.map(\.nodeID)).subtracting(remote.unenrolledIDs)
        // A fleet that removed this Mac cannot bring its members back here.
        let remoteRelists = remote.fleetEpoch > currentEpoch && !remote.unenrolledIDs.contains(localNodeID)
        var mergedUnenrolled = remoteRelists ? currentUnenrolled.subtracting(remoteIDs) : currentUnenrolled
        for id in remote.unenrolledIDs where !(currentEpoch > remote.fleetEpoch && currentIDs.contains(id)) {
            mergedUnenrolled.insert(id)
        }
        mergedUnenrolled.remove(localNodeID)

        var nodesByID = Dictionary(uniqueKeysWithValues: currentNodes.map { ($0.id, $0) })
        var removedIDs: [String] = []
        for uid in mergedUnenrolled where uid != localNodeID {
            if nodesByID.removeValue(forKey: uid) != nil {
                removedIDs.append(uid)
            }
        }

        var inheritedIDs: [String] = []
        for member in remote.members {
            guard member.nodeID != localNodeID else { continue }
            guard !mergedUnenrolled.contains(member.nodeID) else { continue }
            if var existing = nodesByID[member.nodeID] {
                if remote.fleetEpoch > currentEpoch {
                    existing.customLabel = member.customLabel
                }
                existing.displayName = member.displayName
                if !existing.isOnline, !InterfaceClassifier.isLoopbackAddress(member.hostAddress) {
                    existing.hostAddress = member.hostAddress
                    existing.port = member.port
                }
                nodesByID[member.nodeID] = existing
            } else {
                nodesByID[member.nodeID] = member.toOfflineFleetNode()
                inheritedIDs.append(member.nodeID)
            }
        }

        // Preserve local node first, then deterministic sort by display name
        let orderedNodes = nodesByID.values.sorted { a, b in
            if a.isLocal != b.isLocal { return a.isLocal }
            return a.effectiveName.localizedCaseInsensitiveCompare(b.effectiveName) == .orderedAscending
        }

        let adoptRemotePlan = remote.fleetEpoch > currentEpoch
        let nextPlan = adoptRemotePlan ? remote.rolePlan : currentRolePlan
        let nextEpoch = max(currentEpoch, remote.fleetEpoch)

        return RosterMergeResult(
            nodes: orderedNodes,
            unenrolledIDs: mergedUnenrolled,
            rolePlan: nextPlan,
            fleetEpoch: nextEpoch,
            inheritedNodeIDs: inheritedIDs,
            removedNodeIDs: removedIDs,
            didApplyRemotePlan: adoptRemotePlan
        )
    }
}
