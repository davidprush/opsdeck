import Foundation
import OpsDeckCore

public struct RolePlanSnapshot: Codable, Equatable, Sendable {
    public var roles: [FleetRole]
    /// Maps roleID -> ordered list of assigned nodeIDs
    public var assignments: [String: [String]]

    public init(roles: [FleetRole] = [], assignments: [String: [String]] = [:]) {
        self.roles = roles
        self.assignments = assignments
    }

    public func roles(on nodeID: String) -> [FleetRole] {
        roles.filter { role in
            (assignments[role.id] ?? []).contains(nodeID)
        }
    }

    public func nodeIDs(for roleID: String) -> [String] {
        assignments[roleID] ?? []
    }

    /// Every role on an unavailable Mac, also when an online Mac has it. Views use heldOnlyOffline instead.
    func heldRoles(in nodes: [FleetNode]) -> [HeldRoleItem] {
        let offlineByID = Dictionary(uniqueKeysWithValues: nodes.filter { !$0.isOnline }.map { ($0.id, $0) })
        var items: [HeldRoleItem] = []
        for role in roles {
            for nid in assignments[role.id] ?? [] {
                if let offlineNode = offlineByID[nid] {
                    items.append(HeldRoleItem(role: role, offlineNodeID: nid, offlineNodeName: offlineNode.effectiveName))
                }
            }
        }
        return items
    }

    /// Held roles with no online Mac. A role that an online Mac also has is a copy, so it needs no move.
    public func heldOnlyOffline(in nodes: [FleetNode]) -> [HeldRoleItem] {
        let onlineIDs = Set(nodes.filter(\.isOnline).map(\.id))
        return heldRoles(in: nodes).filter { onlineIDs.isDisjoint(with: nodeIDs(for: $0.role.id)) }
    }

    /// The roles that heldOnlyOffline(in:) reports for one Mac.
    public func heldOnlyOffline(on nodeID: String, in nodes: [FleetNode]) -> [FleetRole] {
        heldOnlyOffline(in: nodes).filter { $0.offlineNodeID == nodeID }.map(\.role)
    }

    /// Describes the roles of an unavailable Mac. Nil when it has none.
    public func offlineRolesNote(on nodeID: String, in nodes: [FleetNode]) -> String? {
        let held = heldOnlyOffline(on: nodeID, in: nodes)
        let shared = roles(on: nodeID).filter { !held.contains($0) }
        var parts: [String] = []
        if !held.isEmpty {
            parts.append("Held \(held.count == 1 ? "role" : "roles") (\(held.map(\.name).joined(separator: ", "))) can be planned onto an online Mac.")
        }
        if !shared.isEmpty {
            parts.append("Also on an online Mac: \(shared.map(\.name).joined(separator: ", ")).")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

public struct RolePlanOutcome: Equatable, Sendable {
    public let snapshot: RolePlanSnapshot
    public let undoRecord: RoleUndoRecord?
    public let eventMessage: String
    public let didChange: Bool

    public init(snapshot: RolePlanSnapshot, undoRecord: RoleUndoRecord?, eventMessage: String, didChange: Bool) {
        self.snapshot = snapshot
        self.undoRecord = undoRecord
        self.eventMessage = eventMessage
        self.didChange = didChange
    }
}

public enum RolePlanner {
    public static func defineRole(
        in snapshot: RolePlanSnapshot,
        name: String,
        roleClass: RoleClass,
        notes: String = ""
    ) -> RolePlanOutcome {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return RolePlanOutcome(snapshot: snapshot, undoRecord: nil, eventMessage: "Role name cannot be empty", didChange: false)
        }
        if snapshot.roles.contains(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return RolePlanOutcome(snapshot: snapshot, undoRecord: nil, eventMessage: "Role \(trimmed) already exists", didChange: false)
        }
        var next = snapshot
        let role = FleetRole(name: trimmed, roleClass: roleClass, notes: notes)
        next.roles.append(role)
        next.assignments[role.id] = []
        let undo = RoleUndoRecord(
            summary: "Define role \(trimmed)",
            previousRoles: snapshot.roles,
            previousAssignments: snapshot.assignments
        )
        return RolePlanOutcome(
            snapshot: next,
            undoRecord: undo,
            eventMessage: "Defined role \(trimmed) (\(roleClass.displayName))",
            didChange: true
        )
    }

    public static func deleteRole(in snapshot: RolePlanSnapshot, roleID: String) -> RolePlanOutcome {
        guard let role = snapshot.roles.first(where: { $0.id == roleID }) else {
            return RolePlanOutcome(snapshot: snapshot, undoRecord: nil, eventMessage: "Role not found", didChange: false)
        }
        var next = snapshot
        next.roles.removeAll { $0.id == roleID }
        next.assignments.removeValue(forKey: roleID)
        let undo = RoleUndoRecord(
            summary: "Delete role \(role.name)",
            previousRoles: snapshot.roles,
            previousAssignments: snapshot.assignments
        )
        return RolePlanOutcome(
            snapshot: next,
            undoRecord: undo,
            eventMessage: "Deleted role \(role.name) from plan",
            didChange: true
        )
    }

    public static func apply(
        _ action: RolePlanAction,
        to snapshot: RolePlanSnapshot,
        nodes: [FleetNode]
    ) -> RolePlanOutcome {
        func rName(_ id: String) -> String { snapshot.roles.first(where: { $0.id == id })?.name ?? id }
        func nName(_ id: String) -> String { nodes.first(where: { $0.id == id })?.effectiveName ?? id }

        var next = snapshot
        let msg: String

        switch action {
        case .assign(let roleID, let toNodeID):
            guard snapshot.roles.contains(where: { $0.id == roleID }) else {
                return RolePlanOutcome(snapshot: snapshot, undoRecord: nil, eventMessage: "Role not found", didChange: false)
            }
            var list = next.assignments[roleID] ?? []
            if list.contains(toNodeID) {
                return RolePlanOutcome(snapshot: snapshot, undoRecord: nil, eventMessage: "\(rName(roleID)) already on \(nName(toNodeID))", didChange: false)
            }
            list.append(toNodeID)
            next.assignments[roleID] = list
            msg = "\(rName(roleID)) planned on \(nName(toNodeID))"

        case .move(let roleID, let fromNodeID, let toNodeID):
            guard fromNodeID != toNodeID, snapshot.roles.contains(where: { $0.id == roleID }) else {
                return RolePlanOutcome(snapshot: snapshot, undoRecord: nil, eventMessage: "No move required", didChange: false)
            }
            var list = next.assignments[roleID] ?? []
            list.removeAll { $0 == fromNodeID }
            if !list.contains(toNodeID) {
                list.append(toNodeID)
            }
            next.assignments[roleID] = list
            msg = "\(rName(roleID)) planned: \(nName(fromNodeID)) → \(nName(toNodeID))"

        case .share(let roleID, let additionalNodeID):
            guard snapshot.roles.contains(where: { $0.id == roleID }) else {
                return RolePlanOutcome(snapshot: snapshot, undoRecord: nil, eventMessage: "Role not found", didChange: false)
            }
            var list = next.assignments[roleID] ?? []
            if list.contains(additionalNodeID) {
                return RolePlanOutcome(snapshot: snapshot, undoRecord: nil, eventMessage: "\(rName(roleID)) already shared on \(nName(additionalNodeID))", didChange: false)
            }
            list.append(additionalNodeID)
            next.assignments[roleID] = list
            msg = "\(rName(roleID)) shared onto \(nName(additionalNodeID))"

        case .unassign(let roleID, let fromNodeID):
            var list = next.assignments[roleID] ?? []
            guard list.contains(fromNodeID) else {
                return RolePlanOutcome(snapshot: snapshot, undoRecord: nil, eventMessage: "Role not assigned on node", didChange: false)
            }
            list.removeAll { $0 == fromNodeID }
            next.assignments[roleID] = list
            msg = "\(rName(roleID)) unassigned from \(nName(fromNodeID))"

        case .merge(let sourceRoleID, let intoRoleID):
            guard sourceRoleID != intoRoleID,
                  let src = snapshot.roles.first(where: { $0.id == sourceRoleID }),
                  let dst = snapshot.roles.first(where: { $0.id == intoRoleID }) else {
                return RolePlanOutcome(snapshot: snapshot, undoRecord: nil, eventMessage: "Invalid merge target", didChange: false)
            }
            var dstNodes = next.assignments[intoRoleID] ?? []
            for nid in next.assignments[sourceRoleID] ?? [] where !dstNodes.contains(nid) {
                dstNodes.append(nid)
            }
            next.assignments[intoRoleID] = dstNodes
            next.assignments.removeValue(forKey: sourceRoleID)
            next.roles.removeAll { $0.id == sourceRoleID }
            msg = "Merged role \(src.name) into \(dst.name)"

        case .moveHeld(let roleID, let fromOfflineNodeID, let toOnlineNodeID):
            guard fromOfflineNodeID != toOnlineNodeID, snapshot.roles.contains(where: { $0.id == roleID }) else {
                return RolePlanOutcome(snapshot: snapshot, undoRecord: nil, eventMessage: "Invalid held-role move", didChange: false)
            }
            var list = next.assignments[roleID] ?? []
            list.removeAll { $0 == fromOfflineNodeID }
            if !list.contains(toOnlineNodeID) {
                list.append(toOnlineNodeID)
            }
            next.assignments[roleID] = list
            msg = "Held role \(rName(roleID)) planned onto \(nName(toOnlineNodeID))"
        }

        let undo = RoleUndoRecord(
            summary: msg,
            previousRoles: snapshot.roles,
            previousAssignments: snapshot.assignments
        )
        return RolePlanOutcome(snapshot: next, undoRecord: undo, eventMessage: msg, didChange: true)
    }

    public static func undo(_ record: RoleUndoRecord) -> RolePlanSnapshot {
        RolePlanSnapshot(roles: record.previousRoles, assignments: record.previousAssignments)
    }

    public static func removeNode(_ nodeID: String, from snapshot: RolePlanSnapshot) -> RolePlanSnapshot {
        var next = snapshot
        for key in next.assignments.keys {
            next.assignments[key]?.removeAll { $0 == nodeID }
        }
        return next
    }
}
