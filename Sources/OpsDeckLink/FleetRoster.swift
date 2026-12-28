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
    public var alternateAddresses: [String]?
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
        alternateAddresses: [String]? = nil,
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
        self.alternateAddresses = alternateAddresses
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
        self.alternateAddresses = node.alternateAddresses.isEmpty ? nil : node.alternateAddresses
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
            alternateAddresses: alternateAddresses ?? [],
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
    /// - With additionsOnly, only adds members that are not already linked and not unenrolled here; it never removes,
    ///   restores or renames a linked Mac, never changes the role plan, and never raises the epoch
    /// - With protectedIDs (the Macs already linked here when the sender joined by pairing), the sender may add Macs and
    ///   may change Macs outside that set, but never removes, restores or renames a Mac in it, never changes the roles
    ///   held by a Mac in it, and never raises the epoch
    public static func merge(
        remote: FleetRosterSnapshot,
        localNodeID: String,
        currentNodes: [FleetNode],
        currentUnenrolled: Set<String>,
        currentRolePlan: RolePlanSnapshot,
        currentEpoch: UInt64,
        additionsOnly: Bool = false,
        protectedIDs: Set<String> = []
    ) -> RosterMergeResult {
        // Local node can never be unenrolled from itself
        let currentIDs = Set(currentNodes.map(\.id))
        let remoteIDs = Set(remote.members.map(\.nodeID)).subtracting(remote.unenrolledIDs)
        // A fleet that removed this Mac cannot bring its members back here.
        let remoteRelists = remote.fleetEpoch > currentEpoch && !remote.unenrolledIDs.contains(localNodeID)
        // An additions-only roster (received during pairing, or from a Mac that was not linked before it arrived)
        // neither removes nor restores any Mac.
        var mergedUnenrolled = (remoteRelists && !additionsOnly) ? currentUnenrolled.subtracting(remoteIDs) : currentUnenrolled
        // A later roster from a Mac that joined by pairing does not restore a Mac that was already linked when it joined.
        mergedUnenrolled.formUnion(protectedIDs.intersection(currentUnenrolled))
        if !additionsOnly {
            for id in remote.unenrolledIDs where !(currentEpoch > remote.fleetEpoch && currentIDs.contains(id)) {
                // It does not remove a Mac that was already linked when it joined.
                guard !protectedIDs.contains(id) else { continue }
                mergedUnenrolled.insert(id)
            }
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
                // An additions-only roster does not rename a Mac that is already linked, and a later roster from a
                // Mac that joined by pairing does not rename a Mac that was already linked when it joined.
                if !additionsOnly && !protectedIDs.contains(member.nodeID) {
                    if remote.fleetEpoch > currentEpoch {
                        existing.customLabel = member.customLabel
                    }
                    existing.displayName = member.displayName
                }
                // Never overwrite a locally known non-loopback address with a remote roster's address.
                // Merge remote addresses into alternateAddresses so multi-endpoint fallback stays rich.
                let remoteCandidates = ([member.hostAddress] + (member.alternateAddresses ?? []))
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty && !InterfaceClassifier.isLoopbackAddress($0) }
                if existing.hostAddress.isEmpty || InterfaceClassifier.isLoopbackAddress(existing.hostAddress),
                   let firstUsable = remoteCandidates.first {
                    existing.hostAddress = firstUsable
                    existing.port = member.port
                }
                var mergedAlts = existing.alternateAddresses
                for candidate in remoteCandidates where candidate != existing.hostAddress && !mergedAlts.contains(candidate) {
                    mergedAlts.append(candidate)
                }
                if mergedAlts.count > 6 {
                    mergedAlts = Array(mergedAlts.prefix(6))
                }
                existing.alternateAddresses = mergedAlts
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

        // An additions-only roster does not change the role plan, and does not raise the epoch,
        // so a later roster from an established Mac still decides removals, renames and the plan.
        let restricted = additionsOnly || !protectedIDs.isEmpty
        let adoptRemotePlan = !restricted && remote.fleetEpoch > currentEpoch
        var nextPlan = adoptRemotePlan ? remote.rolePlan : currentRolePlan
        // A later roster from a Mac that joined by pairing may change the plan for Macs outside its remembered set,
        // but the roles held by each Mac in that set stay as they are here.
        let adoptPlanOutsideProtected = !additionsOnly && !protectedIDs.isEmpty && remote.fleetEpoch > currentEpoch
        if adoptPlanOutsideProtected {
            nextPlan = Self.planKeepingProtected(local: currentRolePlan, remote: remote.rolePlan, protectedIDs: protectedIDs)
        }
        let nextEpoch = restricted ? currentEpoch : max(currentEpoch, remote.fleetEpoch)

        return RosterMergeResult(
            nodes: orderedNodes,
            unenrolledIDs: mergedUnenrolled,
            rolePlan: nextPlan,
            fleetEpoch: nextEpoch,
            inheritedNodeIDs: inheritedIDs,
            removedNodeIDs: removedIDs,
            didApplyRemotePlan: adoptRemotePlan || (adoptPlanOutsideProtected && nextPlan != currentRolePlan)
        )
    }

    /// The remote plan, except that every protected Mac keeps exactly the roles it holds in the local plan.
    /// A role that a protected Mac holds keeps its local definition, and stays defined if the remote plan dropped it.
    static func planKeepingProtected(
        local: RolePlanSnapshot,
        remote: RolePlanSnapshot,
        protectedIDs: Set<String>
    ) -> RolePlanSnapshot {
        func held(_ plan: RolePlanSnapshot, _ nodeID: String) -> Set<String> {
            Set(plan.assignments.filter { $0.value.contains(nodeID) }.keys)
        }
        var roles = remote.roles
        var assignments = remote.assignments.mapValues { $0.filter { !protectedIDs.contains($0) } }
        for pid in protectedIDs.sorted() {
            for roleID in held(local, pid).sorted() {
                if let localRole = local.roles.first(where: { $0.id == roleID }) {
                    if let idx = roles.firstIndex(where: { $0.id == roleID }) {
                        roles[idx] = localRole
                    } else {
                        roles.append(localRole)
                    }
                }
                var list = assignments[roleID] ?? []
                if !list.contains(pid) { list.append(pid) }
                assignments[roleID] = list
            }
        }
        assignments = assignments.filter { !$0.value.isEmpty }
        return RolePlanSnapshot(roles: roles, assignments: assignments)
    }
}
