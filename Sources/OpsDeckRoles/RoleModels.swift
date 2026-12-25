import Foundation
import OpsDeckCore

public enum RoleClass: String, Codable, CaseIterable, Identifiable, Sendable {
    case service
    case pinned
    case client
    case capability
    case label

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .service: return "Service"
        case .pinned: return "Pinned"
        case .client: return "Client"
        case .capability: return "Capability"
        case .label: return "Label"
        }
    }

    public var glyph: String {
        switch self {
        case .service: return "●"
        case .pinned: return "■"
        case .client: return "◇"
        case .capability: return "○"
        case .label: return "▲"
        }
    }

    public var description: String {
        switch self {
        case .service: return "Long-running host role (e.g. Library host, App host, Fleet collector)"
        case .pinned: return "Anchor role pinned to a specific Mac unless explicitly replanned"
        case .client: return "Access or client endpoint role (e.g. Remote access)"
        case .capability: return "Hardware or workload capability (e.g. Media production, Local models)"
        case .label: return "Organizational tag or group label"
        }
    }
}

public struct FleetRole: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var roleClass: RoleClass
    public var notes: String

    public init(id: String = UUID().uuidString, name: String, roleClass: RoleClass, notes: String = "") {
        self.id = id
        self.name = name
        self.roleClass = roleClass
        self.notes = notes
    }

    public var isPinnedClass: Bool {
        roleClass == .pinned
    }

    public func toPersisted() -> PersistedRoleRecord {
        PersistedRoleRecord(id: id, name: name, roleClassRaw: roleClass.rawValue, notes: notes)
    }

    public static func fromPersisted(_ rec: PersistedRoleRecord) -> FleetRole {
        FleetRole(
            id: rec.id,
            name: rec.name,
            roleClass: RoleClass(rawValue: rec.roleClassRaw) ?? .service,
            notes: rec.notes
        )
    }
}

public enum RolePlanAction: Equatable, Sendable {
    case assign(roleID: String, toNodeID: String)
    case move(roleID: String, fromNodeID: String, toNodeID: String)
    case share(roleID: String, additionalNodeID: String)
    case unassign(roleID: String, fromNodeID: String)
    case merge(sourceRoleID: String, intoRoleID: String)
    case moveHeld(roleID: String, fromOfflineNodeID: String, toOnlineNodeID: String)

    public func confirmationTitle(roles: [FleetRole], nodes: [FleetNode]) -> String {
        func rName(_ id: String) -> String { roles.first(where: { $0.id == id })?.name ?? id }
        func nName(_ id: String) -> String { nodes.first(where: { $0.id == id })?.effectiveName ?? id }
        switch self {
        case .assign(let r, let to):
            return "Assign \(rName(r)) → \(nName(to))?"
        case .move(let r, let from, let to):
            return "Plan move: \(rName(r)) from \(nName(from)) → \(nName(to))?"
        case .share(let r, let to):
            return "Share \(rName(r)) with \(nName(to))?"
        case .unassign(let r, let from):
            return "Remove \(rName(r)) from \(nName(from)) in plan?"
        case .merge(let src, let dst):
            return "Merge role \(rName(src)) into \(rName(dst))?"
        case .moveHeld(let r, let from, let to):
            return "Plan held-role move: \(rName(r)) from unavailable \(nName(from)) → \(nName(to))?"
        }
    }

    public func confirmationDetail() -> String {
        "Updates the shared OpsDeck role plan only. Nothing changes on any remote Mac. This planned change can be undone."
    }
}

public struct RoleUndoRecord: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let summary: String
    public let timestamp: Date
    public let previousRoles: [FleetRole]
    public let previousAssignments: [String: [String]]
    /// Set when this step removed a Mac, so undo can link it again.
    public let removedNode: FleetNode?

    public init(
        id: UUID = UUID(),
        summary: String,
        timestamp: Date = Date(),
        previousRoles: [FleetRole],
        previousAssignments: [String: [String]],
        removedNode: FleetNode? = nil
    ) {
        self.id = id
        self.summary = summary
        self.timestamp = timestamp
        self.previousRoles = previousRoles
        self.previousAssignments = previousAssignments
        self.removedNode = removedNode
    }
}

extension RoleUndoRecord {
    public func toPersisted() -> PersistedUndoRecord {
        PersistedUndoRecord(
            id: id,
            summary: summary,
            timestamp: timestamp,
            previousRoles: previousRoles.map { $0.toPersisted() },
            previousAssignments: previousAssignments,
            removedPeer: removedNode.map { PersistedPeerRecord(node: $0, fleetPSK: "") }
        )
    }

    public static func fromPersisted(_ record: PersistedUndoRecord) -> RoleUndoRecord {
        RoleUndoRecord(
            id: record.id,
            summary: record.summary,
            timestamp: record.timestamp,
            previousRoles: record.previousRoles.map(FleetRole.fromPersisted),
            previousAssignments: record.previousAssignments,
            removedNode: record.removedPeer?.toOfflineFleetNode()
        )
    }
}

public struct HeldRoleItem: Equatable, Identifiable, Sendable {
    public var id: String { "\(role.id)::\(offlineNodeID)" }
    public let role: FleetRole
    public let offlineNodeID: String
    public let offlineNodeName: String

    public init(role: FleetRole, offlineNodeID: String, offlineNodeName: String) {
        self.role = role
        self.offlineNodeID = offlineNodeID
        self.offlineNodeName = offlineNodeName
    }
}
