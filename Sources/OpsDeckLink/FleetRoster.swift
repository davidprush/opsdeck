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
    public var addressOrderLocked: Bool?
    public var nameAliases: [String]?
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
        addressOrderLocked: Bool? = nil,
        nameAliases: [String]? = nil,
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
        self.addressOrderLocked = addressOrderLocked
        self.nameAliases = nameAliases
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
        self.addressOrderLocked = node.addressOrderLocked
        self.nameAliases = node.nameAliases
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
            addressOrderLocked: addressOrderLocked,
            nameAliases: nameAliases,
            port: port,
            linkType: (linkType != .loopback && PeerAddressing.isTailscaleAddress(hostAddress)) ? .tailscale : linkType,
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

extension RosterMemberEntry {
    private enum EncodingKeys: String, CodingKey {
        case nodeID, displayName, customLabel, chipName, coreSummary, hardwareSummary
        case memoryTotalGB, hostAddress, alternateAddresses, addressOrderLocked, nameAliases
        case port, linkType, tlsFingerprint, publicKeyBase64
    }

    /// Older builds cannot decode the Tailscale case. Send the existing VPN value instead;
    /// each Mac classifies the link from the address it actually connects to.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: EncodingKeys.self)
        try c.encode(nodeID, forKey: .nodeID)
        try c.encode(displayName, forKey: .displayName)
        try c.encodeIfPresent(customLabel, forKey: .customLabel)
        try c.encode(chipName, forKey: .chipName)
        try c.encode(coreSummary, forKey: .coreSummary)
        try c.encode(hardwareSummary, forKey: .hardwareSummary)
        try c.encode(memoryTotalGB, forKey: .memoryTotalGB)
        try c.encode(hostAddress, forKey: .hostAddress)
        try c.encodeIfPresent(alternateAddresses, forKey: .alternateAddresses)
        try c.encodeIfPresent(addressOrderLocked, forKey: .addressOrderLocked)
        try c.encodeIfPresent(nameAliases, forKey: .nameAliases)
        try c.encode(port, forKey: .port)
        try c.encode(linkType == .tailscale ? LinkType.vpn : linkType, forKey: .linkType)
        try c.encode(tlsFingerprint, forKey: .tlsFingerprint)
        try c.encode(publicKeyBase64, forKey: .publicKeyBase64)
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
                    if existing.displayName != member.displayName, !existing.displayName.isEmpty {
                        var aliases = existing.nameAliases ?? []
                        if !aliases.contains(where: { $0.caseInsensitiveCompare(existing.displayName) == .orderedSame }) {
                            aliases.append(existing.displayName)
                        }
                        existing.nameAliases = aliases
                    }
                    existing.displayName = member.displayName
                }
                // Never overwrite a locally known non-loopback address with a remote roster's address.
                // A user-configured order is kept exactly; remote addresses are only appended.
                let remoteCandidates = ([member.hostAddress] + (member.alternateAddresses ?? []))
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty && !InterfaceClassifier.isLoopbackAddress($0) }
                var locked = existing.addressOrderLocked == true
                // A remote user-configured order is adopted only when this Mac has not locked its own order.
                if !locked, member.addressOrderLocked == true, let firstRemote = remoteCandidates.first {
                    existing.hostAddress = firstRemote
                    existing.alternateAddresses = Array(remoteCandidates.dropFirst())
                    existing.addressOrderLocked = true
                    existing.port = member.port
                    locked = true
                }
                if !locked,
                   existing.hostAddress.isEmpty || InterfaceClassifier.isLoopbackAddress(existing.hostAddress),
                   let firstUsable = remoteCandidates.first {
                    existing.hostAddress = firstUsable
                    existing.port = member.port
                }
                var mergedAlts = existing.alternateAddresses
                for candidate in remoteCandidates where candidate.caseInsensitiveCompare(existing.hostAddress) != .orderedSame
                    && !mergedAlts.contains(where: { $0.caseInsensitiveCompare(candidate) == .orderedSame }) {
                    mergedAlts.append(candidate)
                }
                if !locked, mergedAlts.count > 12 {
                    // Keep Tailscale alternates if the cap would otherwise drop them.
                    let tail = mergedAlts.filter { PeerAddressing.isTailscaleAddress($0) }
                    var kept = Array(mergedAlts.prefix(12))
                    for address in tail where !kept.contains(address) {
                        if let drop = kept.lastIndex(where: { !PeerAddressing.isTailscaleAddress($0) }) {
                            kept[drop] = address
                        }
                    }
                    mergedAlts = kept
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
