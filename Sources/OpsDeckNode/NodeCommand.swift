import Foundation
import OpsDeckCore
import OpsDeckRoles

public struct NodeCommandError: Error, LocalizedError, Equatable, Sendable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }
}

/// The opsdeckctl commands that a fleet node carries out.
public enum NodeCommand: Equatable, Sendable {
    case pair
    case status
    case code(rotate: Bool)
    case listRoles
    case defineRole(name: String, roleClass: RoleClass, notes: String)
    case assignRole(role: String, mac: String)
    case moveRole(role: String, from: String, to: String)
    case mergeRole(source: String, into: String)
    case removeSystem(mac: String)
    case undo

    public static func parse(_ arguments: [String]) throws -> NodeCommand {
        func values(_ usage: String, from index: Int, count: Int) throws -> [String] {
            let rest = Array(arguments.dropFirst(index))
            guard rest.count == count, !rest.contains(where: { $0.hasPrefix("--") || $0.isEmpty }) else {
                throw NodeCommandError("Usage: opsdeckctl \(usage)")
            }
            return rest
        }
        switch (arguments.first, arguments.dropFirst().first) {
        case ("pair", _):
            _ = try values("pair", from: 1, count: 0)
            return .pair
        case ("status", _):
            _ = try values("status", from: 1, count: 0)
            return .status
        case ("code", "--rotate"):
            _ = try values("code --rotate", from: 2, count: 0)
            return .code(rotate: true)
        case ("code", _):
            _ = try values("code [--rotate]", from: 1, count: 0)
            return .code(rotate: false)
        case ("role", "list"):
            _ = try values("role list", from: 2, count: 0)
            return .listRoles
        case ("role", "define"):
            return try parseDefine(Array(arguments.dropFirst(2)))
        case ("role", "assign"):
            let v = try values("role assign ROLE MAC", from: 2, count: 2)
            return .assignRole(role: v[0], mac: v[1])
        case ("role", "move"):
            let v = try values("role move ROLE FROM_MAC TO_MAC", from: 2, count: 3)
            return .moveRole(role: v[0], from: v[1], to: v[2])
        case ("role", "merge"):
            let v = try values("role merge ROLE INTO_ROLE", from: 2, count: 2)
            return .mergeRole(source: v[0], into: v[1])
        case ("role", _):
            throw NodeCommandError("Usage: opsdeckctl role list|define|assign|move|merge")
        case ("system", "remove"):
            let v = try values("system remove MAC", from: 2, count: 1)
            return .removeSystem(mac: v[0])
        case ("system", _):
            throw NodeCommandError("Usage: opsdeckctl system remove MAC")
        case ("undo", _):
            _ = try values("undo", from: 1, count: 0)
            return .undo
        default:
            throw NodeCommandError("Unknown command: \(arguments.joined(separator: " ")). Run opsdeckctl help.")
        }
    }

    private static func parseDefine(_ arguments: [String]) throws -> NodeCommand {
        let classes = RoleClass.allCases.map(\.rawValue).joined(separator: "|")
        let usage = NodeCommandError("Usage: opsdeckctl role define NAME [--class \(classes)] [--notes TEXT]")
        guard let name = arguments.first, !name.hasPrefix("--") else { throw usage }
        var roleClass = RoleClass.service
        var notes = ""
        var rest = arguments.dropFirst()
        while let option = rest.popFirst() {
            guard let value = rest.popFirst() else { throw usage }
            switch option {
            case "--class":
                guard let parsed = RoleClass(rawValue: value.lowercased()) else { throw usage }
                roleClass = parsed
            case "--notes":
                notes = value
            default:
                throw usage
            }
        }
        return .defineRole(name: name, roleClass: roleClass, notes: notes)
    }
}

public struct NodeRequest: Codable, Sendable {
    public var arguments: [String]
    /// The epoch of the confirmation that the user answered with y. Nil asks for that confirmation.
    public var confirmedEpoch: UInt64?

    public init(arguments: [String], confirmedEpoch: UInt64? = nil) {
        self.arguments = arguments
        self.confirmedEpoch = confirmedEpoch
    }
}

public struct NodeReply: Codable, Equatable, Sendable {
    public struct Confirmation: Codable, Equatable, Sendable {
        public var question: String
        public var detail: String
        public var epoch: UInt64
    }

    public var ok: Bool
    public var text: String
    public var confirmation: Confirmation?

    static func failure(_ message: String) -> NodeReply {
        NodeReply(ok: false, text: message, confirmation: nil)
    }
}

/// Carries out commands on a node. A change is applied only after the caller confirmed exactly that change.
@MainActor
public struct NodeCommandRunner {
    private struct Change {
        var question: String
        var detail: String
        var apply: @MainActor () -> String
    }

    private let node: FleetNodeController
    private let report: NodeReport

    /// kind is nil when no node runs and the command works on saved state.
    public init(node: FleetNodeController, kind: NodeKind?) {
        self.node = node
        self.report = NodeReport(node: node, kind: kind)
    }

    /// For the one-shot CLI when no node is running. A pairing request serves the run loop until
    /// the background lookup finishes; the Tailscale CLI still runs off the main actor.
    public func runForOneShotCLI(_ request: NodeRequest) -> NodeReply {
        guard (try? NodeCommand.parse(request.arguments)) == .pair else { return run(request) }
        var finished: NodeReply?
        Task { @MainActor in
            finished = await runAsync(request)
        }
        let timer = Timer(timeInterval: 0.02, repeats: true) { _ in }
        RunLoop.main.add(timer, forMode: .default)
        defer { timer.invalidate() }
        while finished == nil {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        return finished!
    }

    public func runAsync(_ request: NodeRequest) async -> NodeReply {
        if (try? NodeCommand.parse(request.arguments)) == .pair {
            let text = await report.pairingAsync()
            return NodeReply(ok: true, text: text.withoutControlCharacters)
        }
        return run(request)
    }

    public func run(_ request: NodeRequest) -> NodeReply {
        var reply: NodeReply
        do {
            reply = try execute(NodeCommand.parse(request.arguments), confirmedEpoch: request.confirmedEpoch)
        } catch {
            reply = .failure(error.localizedDescription)
        }
        // Names come from other Macs. Do not let them send control codes to the terminal.
        reply.text = reply.text.withoutControlCharacters
        if let question = reply.confirmation?.question {
            reply.confirmation?.question = question.withoutControlCharacters
        }
        return reply
    }

    private func execute(_ command: NodeCommand, confirmedEpoch: UInt64?) throws -> NodeReply {
        switch command {
        case .pair: return NodeReply(ok: true, text: report.pairing())
        case .status: return NodeReply(ok: true, text: report.status())
        case .listRoles: return NodeReply(ok: true, text: report.roles().joined(separator: "\n"))
        case .code(rotate: false): return NodeReply(ok: true, text: node.pairingCode)
        case .code(rotate: true):
            let code = node.rotatePairingCode()
            return saved("New pairing code: \(code)\nThe old code no longer works. Linked Macs stay linked.")
        default:
            let change = try plan(command)
            guard let confirmedEpoch else {
                return NodeReply(ok: true, text: "", confirmation: .init(
                    question: change.question,
                    detail: change.detail,
                    epoch: node.fleetEpoch
                ))
            }
            guard confirmedEpoch == node.fleetEpoch else {
                throw NodeCommandError("The fleet changed while you were answering. Nothing was changed. Run the command again.")
            }
            return saved(change.apply())
        }
    }

    private func saved(_ text: String) -> NodeReply {
        guard let error = node.saveError else { return NodeReply(ok: true, text: text) }
        return .failure("\(text)\nThis could not be saved and will be lost on restart: \(error)")
    }

    private func plan(_ command: NodeCommand) throws -> Change {
        switch command {
        case .defineRole(let name, let roleClass, let notes):
            let preview = RolePlanner.defineRole(in: node.rolePlan, name: name, roleClass: roleClass, notes: notes)
            guard preview.didChange else { throw NodeCommandError(preview.eventMessage) }
            return Change(question: "Define role \(name) (\(roleClass.displayName))?", detail: Self.planOnly) {
                node.defineRole(name: name, roleClass: roleClass, notes: notes).eventMessage
            }

        case .assignRole(let role, let mac):
            return try change(.assign(roleID: findRole(role).id, toNodeID: findMac(mac).id))

        case .moveRole(let role, let from, let to):
            let (role, source, target) = try (findRole(role), findMac(from), findMac(to))
            guard node.rolePlan.nodeIDs(for: role.id).contains(source.id) else {
                throw NodeCommandError("\(role.name) is not on \(source.effectiveName).")
            }
            guard source.id != target.id else {
                throw NodeCommandError("\(role.name) is already on \(target.effectiveName).")
            }
            let isHeld = node.rolePlan.heldOnlyOffline(on: source.id, in: node.nodes).contains(role)
            return try change(isHeld && target.isOnline
                ? .moveHeld(roleID: role.id, fromOfflineNodeID: source.id, toOnlineNodeID: target.id)
                : .move(roleID: role.id, fromNodeID: source.id, toNodeID: target.id))

        case .mergeRole(let source, let into):
            return try change(.merge(sourceRoleID: findRole(source).id, intoRoleID: findRole(into).id))

        case .removeSystem(let mac):
            let target = try findMac(mac)
            guard !target.isLocal else {
                throw NodeCommandError("\(target.effectiveName) is this Mac. It always stays in its own fleet.")
            }
            return Change(
                question: "Remove \(target.effectiveName) from the OpsDeck fleet?",
                detail: "Unlinks it in OpsDeck and takes it out of the role plan. No other setting or file on that Mac changes. This can be undone."
            ) {
                node.removeNode(target)
                let note = node.canLink ? "" : "\nNo OpsDeck node runs here, so that Mac was not told."
                return "Removed \(target.effectiveName) from fleet" + note
            }

        case .undo:
            guard let last = node.undoStack.last else { throw NodeCommandError("Nothing to undo.") }
            return Change(question: "Undo: \(last.summary)?", detail: Self.planOnly) {
                "Undid: \(node.undoLastChange() ?? last.summary)"
            }

        case .pair, .status, .code, .listRoles:
            throw NodeCommandError("Not a change.")
        }
    }

    private static let planOnly = "Updates OpsDeck's own fleet list and role plan only. Nothing changes on any remote Mac."

    private func change(_ action: RolePlanAction) throws -> Change {
        let preview = RolePlanner.apply(action, to: node.rolePlan, nodes: node.nodes)
        guard preview.didChange else { throw NodeCommandError(preview.eventMessage) }
        return Change(
            question: action.confirmationTitle(roles: node.rolePlan.roles, nodes: node.nodes),
            detail: action.confirmationDetail()
        ) {
            node.applyRoleAction(action).eventMessage
        }
    }

    private func findRole(_ query: String) throws -> FleetRole {
        try find(query, in: node.rolePlan.roles, kind: "role", id: \.id, name: \.name)
    }

    private func findMac(_ query: String) throws -> FleetNode {
        if query.lowercased() == "this", let local = node.nodes.first(where: \.isLocal) {
            return local
        }
        return try find(query, in: node.nodes, kind: "Mac", id: \.id, name: \.effectiveName)
    }

    /// Matches a full name, or an id from its first 4 characters on.
    private func find<T>(_ query: String, in items: [T], kind: String, id: (T) -> String, name: (T) -> String) throws -> T {
        var matches = items.filter { name($0).caseInsensitiveCompare(query) == .orderedSame }
        if matches.isEmpty, query.count >= 4 {
            matches = items.filter { id($0).lowercased().hasPrefix(query.lowercased()) }
        }
        if matches.count == 1 { return matches[0] }
        if matches.isEmpty {
            let known = items.map(name).joined(separator: ", ")
            throw NodeCommandError("No \(kind) called \(query). " + (known.isEmpty ? "None is defined yet." : "Known: \(known)."))
        }
        let ids = matches.map { String(id($0).prefix(8)) }.joined(separator: ", ")
        throw NodeCommandError("More than one \(kind) is called \(query). Use an id instead: \(ids).")
    }
}

extension String {
    var withoutControlCharacters: String {
        String(String.UnicodeScalarView(unicodeScalars.filter { $0 == "\n" || $0.properties.generalCategory != .control }))
    }
}
