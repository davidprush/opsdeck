import Foundation
import Testing
@testable import OpsDeckCore
@testable import OpsDeckLink
@testable import OpsDeckRoles
@testable import OpsDeckNode
@testable import OpsDeckUI

@Suite("Headless node and opsdeckctl", .serialized)
@MainActor
struct HeadlessNodeTests {
    private func makeStateFolder() -> URL {
        // Short, because a socket path holds 103 bytes at most.
        URL(fileURLWithPath: "/tmp/od-\(UUID().uuidString.prefix(8))", isDirectory: true)
    }

    private func peer(_ id: String, name: String, online: Bool = true, host: String = "peer.local") -> FleetNode {
        FleetNode(id: id, displayName: name, chipName: "M2", memoryTotalGB: 16, hostAddress: host,
                  tlsFingerprint: "fp-\(id)", reachability: online ? .online : .unavailable)
    }

    /// Answers y to the confirmation of a change.
    private func confirm(_ arguments: String..., on runner: NodeCommandRunner) -> NodeReply {
        let ask = runner.run(NodeRequest(arguments: arguments))
        guard let confirmation = ask.confirmation else { return ask }
        return runner.run(NodeRequest(arguments: arguments, confirmedEpoch: confirmation.epoch))
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(condition())
    }

    @Test("The pairing code is saved, survives a restart and a reset, and changes only on request")
    func testPairingCodePersists() throws {
        let folder = makeStateFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let first = FleetNodeController(stateDirectory: folder)
        let code = first.pairingCode
        #expect(PairingCodeAuth.isValidSixDigitCode(code))
        #expect(FleetNodeController(stateDirectory: folder).pairingCode == code)

        var rotated = first.rotatePairingCode()
        while rotated == code { rotated = first.rotatePairingCode() } // one in a million
        #expect(FleetNodeController(stateDirectory: folder).pairingCode == rotated)
        first.resetFleet()
        #expect(FleetNodeController(stateDirectory: folder).pairingCode == rotated)

        let mode = try FileManager.default.attributesOfItem(atPath: first.store.fileURL.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test("A state file from the previous build keeps its identity and gets a code")
    func testPreviousStateFileLoads() throws {
        let folder = makeStateFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = FleetPersistenceStore(directoryURL: folder)
        let identity = store.loadOrCreateIdentity()
        let text = try String(contentsOf: store.fileURL, encoding: .utf8)
        #expect(!text.contains("pairingCode")) // the fields of the previous build only

        let node = FleetNodeController(stateDirectory: folder)
        #expect(node.localNodeID == identity.nodeID)
        #expect(store.load().pairingCode == node.pairingCode)
    }

    @Test("Only one node can use a saved state, and the conflict names the other one")
    func testOneNodeAtATime() throws {
        let folder = makeStateFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var claim: NodeClaim? = try NodeClaim.acquire(directory: folder, kind: .windowed)
        #expect(throws: NodeConflict(kind: .windowed, pid: getpid())) {
            try NodeClaim.acquire(directory: folder, kind: .headless)
        }
        withExtendedLifetime(claim) {}
        claim = nil
        _ = try NodeClaim.acquire(directory: folder, kind: .headless)
    }

    @Test("Role commands ask first, apply only what was confirmed, and undo across a restart")
    func testRoleCommands() throws {
        let folder = makeStateFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let node = FleetNodeController(stateDirectory: folder)
        node.nodes += [peer("peer-aaaa", name: "Studio"), peer("peer-bbbb", name: "Air", online: false)]
        let runner = NodeCommandRunner(node: node, kind: nil)

        let ask = runner.run(NodeRequest(arguments: ["role", "define", "App host"]))
        #expect(ask.confirmation?.question == "Define role App host (Service)?")
        #expect(node.rolePlan.roles.isEmpty) // asking changes nothing, so n needs no action

        #expect(confirm("role", "define", "App host", on: runner).ok)
        #expect(confirm("role", "define", "Library", "--class", "pinned", on: runner).ok)
        #expect(confirm("role", "assign", "app host", "air", on: runner).ok)
        #expect(runner.run(NodeRequest(arguments: ["status"])).text.contains("HELD"))

        // The question for a role that only an unavailable Mac has says so.
        let held = runner.run(NodeRequest(arguments: ["role", "move", "App host", "Air", "Studio"]))
        #expect(held.confirmation?.question.contains("held-role") == true)

        // With a copy on an online Mac it is not held.
        #expect(confirm("role", "assign", "App host", "Studio", on: runner).ok)
        #expect(!runner.run(NodeRequest(arguments: ["status"])).text.contains("HELD"))
        #expect(confirm("role", "move", "App host", "peer-bbbb", "this", on: runner).ok)
        let appHost = try #require(node.rolePlan.roles.first { $0.name == "App host" })
        #expect(node.rolePlan.nodeIDs(for: appHost.id) == ["peer-aaaa", node.localNodeID])

        #expect(confirm("role", "merge", "App host", "Library", on: runner).ok)
        #expect(node.rolePlan.roles.map(\.name) == ["Library"])

        // A change between the question and the answer cancels the command.
        let stale = runner.run(NodeRequest(arguments: ["undo"]))
        node.renameNode(node.nodes[1], to: "Render box")
        let late = runner.run(NodeRequest(arguments: ["undo"], confirmedEpoch: stale.confirmation?.epoch))
        #expect(!late.ok)

        let restarted = FleetNodeController(stateDirectory: folder)
        #expect(confirm("undo", on: NodeCommandRunner(node: restarted, kind: nil)).ok)
        #expect(restarted.rolePlan.roles.map(\.name) == ["App host", "Library"])
    }

    @Test("Removing a system can be undone with its roles, and this Mac cannot be removed")
    func testRemoveSystemAndUndo() throws {
        let folder = makeStateFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let node = FleetNodeController(stateDirectory: folder)
        node.nodes.append(peer("peer-aaaa", name: "Studio"))
        let runner = NodeCommandRunner(node: node, kind: nil)
        #expect(confirm("role", "define", "App host", on: runner).ok)
        #expect(confirm("role", "assign", "App host", "Studio", on: runner).ok)
        let plan = node.rolePlan

        #expect(!runner.run(NodeRequest(arguments: ["system", "remove", "this"])).ok)
        #expect(confirm("system", "remove", "Studio", on: runner).ok)
        #expect(node.nodes.count == 1)
        #expect(node.unenrolledIDs == ["peer-aaaa"])

        #expect(confirm("undo", on: runner).ok)
        #expect(node.nodes.map(\.id).contains("peer-aaaa"))
        #expect(node.unenrolledIDs.isEmpty)
        #expect(node.rolePlan == plan)
    }

    @Test("Bad commands explain themselves, and names cannot send control codes to the terminal")
    func testCommandErrors() {
        for bad in [["role", "move", "A", "B"], ["role", "define"], ["role", "define", "A", "--class", "x"], ["code", "--new"], ["nope"]] {
            #expect(throws: NodeCommandError.self) { try NodeCommand.parse(bad) }
        }
        let folder = makeStateFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let node = FleetNodeController(stateDirectory: folder)
        node.nodes.append(peer("peer-aaaa", name: "Bad\u{1B}[2JMac"))
        let runner = NodeCommandRunner(node: node, kind: nil)
        #expect(!runner.run(NodeRequest(arguments: ["status"])).text.unicodeScalars.contains("\u{1B}"))
        #expect(runner.run(NodeRequest(arguments: ["role", "assign", "None", "this"])).text.contains("No role called None"))
    }

    @Test("Fleet sync keeps a working address, never adopts loopback, and lets the newer roster decide a removal")
    func testMergeRules() {
        let local = FleetNode(id: "me", displayName: "Me", chipName: "M2", memoryTotalGB: 16, isLocal: true)
        func merge(_ nodes: [FleetNode], _ remote: FleetRosterSnapshot, gone: Set<String> = [], epoch: UInt64) -> RosterMergeResult {
            FleetRosterCoordinator.merge(remote: remote, localNodeID: "me", currentNodes: nodes,
                                         currentUnenrolled: gone, currentRolePlan: RolePlanSnapshot(), currentEpoch: epoch)
        }
        // Each Mac lists itself at 127.0.0.1. That address is this Mac when it is used here.
        let selfEntry = RosterMemberEntry(node: peer("b", name: "B", host: "127.0.0.1"))
        for online in [true, false] {
            let known = peer("b", name: "B", online: online, host: "b.local")
            let merged = merge([local, known], FleetRosterSnapshot(fleetEpoch: 9, members: [selfEntry]), epoch: 1)
            #expect(merged.nodes.first { $0.id == "b" }?.hostAddress == "b.local")
        }
        let elsewhere = FleetRosterSnapshot(fleetEpoch: 9, members: [RosterMemberEntry(node: peer("b", name: "B", host: "b.other"))])
        #expect(merge([local, peer("b", name: "B", host: "b.local")], elsewhere, epoch: 1).nodes[1].hostAddress == "b.local")
        let mergedOffline = merge([local, peer("b", name: "B", online: false, host: "b.local")], elsewhere, epoch: 1).nodes[1]
        #expect(mergedOffline.hostAddress == "b.local")
        #expect(mergedOffline.alternateAddresses.contains("b.other"))

        // A removal arrives, and an older roster cannot bring the Mac back.
        let removal = FleetRosterSnapshot(fleetEpoch: 5, members: [], unenrolledIDs: ["b"])
        #expect(merge([local, peer("b", name: "B")], removal, epoch: 4).nodes.count == 1)
        #expect(merge([local], FleetRosterSnapshot(fleetEpoch: 4, members: [selfEntry]), gone: ["b"], epoch: 5).nodes.count == 1)
        // An undone removal is newer than the removal, in both directions.
        #expect(merge([local], elsewhere, gone: ["b"], epoch: 5).unenrolledIDs.isEmpty)
        #expect(merge([local, peer("b", name: "B")], removal, epoch: 7).nodes.count == 2)
        // A fleet that removed this Mac cannot bring its members back here.
        let removedUs = FleetRosterSnapshot(fleetEpoch: 9, members: [selfEntry], unenrolledIDs: ["me"])
        #expect(merge([local], removedUs, gone: ["b"], epoch: 5).nodes.count == 1)
    }

    @Test("A linked node stays linked over a restart with the same code, and undo restores a removed link on both sides")
    func testLinkSurvivesHeadlessRestart() async throws {
        let folders = [makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let desk = FleetNodeController(stateDirectory: folders[0], preferredPort: 47943)
        var headless = FleetNodeController(stateDirectory: folders[1], preferredPort: 47944)
        let deskID = desk.localNodeID
        let headlessID = headless.localNodeID
        try desk.start(enableBonjour: false)
        try headless.start(enableBonjour: false)
        defer {
            desk.stop()
            headless.stop()
        }
        try await waitUntil { desk.isListening && headless.isListening }

        let code = headless.pairingCode
        try await desk.link(host: "127.0.0.1", port: 47944, code: code,
                            expectedFingerprint: headless.localIdentity.formattedFingerprint)
        try await waitUntil { headless.nodes.contains { $0.id == deskID } }

        headless.stop()
        for _ in 0..<3 { await desk.checkFleet() }
        #expect(desk.nodes.first { $0.id == headlessID }?.isOnline == false)

        headless = FleetNodeController(stateDirectory: folders[1], preferredPort: 47944)
        #expect(headless.nodes.contains { $0.id == deskID })
        try headless.start(enableBonjour: false)
        try await waitUntil { headless.isListening }
        await desk.checkFleet()
        await headless.checkFleet()
        #expect(desk.nodes.first { $0.id == headlessID }?.isOnline == true)
        #expect(headless.nodes.first { $0.id == deskID }?.isOnline == true)
        desk.renameNode(try #require(desk.nodes.first { $0.id == headlessID }), to: "Closet")
        try await desk.link(host: "127.0.0.1", port: 47944, code: code, expectedFingerprint: nil)
        #expect(desk.nodes.first { $0.id == headlessID }?.effectiveName == "Closet")

        // A Mac that this one cannot reach is online while it reaches this one.
        let deskIndex = try #require(headless.nodes.firstIndex { $0.id == deskID })
        let deskPort = headless.nodes[deskIndex].port
        headless.nodes[deskIndex].port = 9
        for _ in 0..<4 {
            await headless.checkFleet()
            await desk.checkFleet()
        }
        try await waitUntil { headless.nodes.first { $0.id == deskID }?.isOnline == true }
        #expect(headless.nodes.first { $0.id == deskID }?.telemetry.uptimeSeconds ?? 0 > 0)
        headless.nodes[deskIndex].port = deskPort

        // Removal reaches the other side, and so does its undo.
        headless.removeNode(try #require(headless.nodes.first { $0.id == deskID }))
        try await waitUntil { !desk.nodes.contains { $0.id == headlessID } }
        headless.undoLastChange()
        try await waitUntil {
            desk.nodes.first { $0.id == headlessID }?.isOnline == true
                && headless.nodes.first { $0.id == deskID }?.isOnline == true
        }

        // After a rotation the old code is refused.
        let rotated = headless.rotatePairingCode()
        if rotated != code {
            await #expect(throws: OpsDeckPairingError.self) {
                try await desk.link(host: "127.0.0.1", port: 47944, code: code, expectedFingerprint: nil)
            }
        }
        try await desk.link(host: "127.0.0.1", port: 47944, code: rotated, expectedFingerprint: nil)
    }

    @Test("opsdeckctl reaches a running node through its private socket, and the port check sees that node")
    func testControlSocket() async throws {
        let folder = makeStateFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let before = try ControlClient.send(NodeRequest(arguments: ["status"]), directory: folder)
        #expect(before == nil)

        let node = FleetNodeController(stateDirectory: folder, preferredPort: 47945)
        let server = try ControlServer(node: node, kind: .headless, claim: NodeClaim.acquire(directory: folder, kind: .headless))
        #expect(NodePort.occupant(of: 47945) == nil)
        try node.start(enableBonjour: false)
        defer { node.stop() }
        let clock = ContinuousClock()
        let socketPath = ControlSocket.path(in: folder)
        let readyDeadline = clock.now.advanced(by: .seconds(20))
        while clock.now < readyDeadline && !(node.isListening && FileManager.default.fileExists(atPath: socketPath)) {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(node.isListening)
        #expect(FileManager.default.fileExists(atPath: socketPath))

        // Both commands are read-only. Under load, the socket or the main actor may take longer to answer.
        func sendWithRetry(_ command: String) async throws -> NodeReply? {
            let deadline = clock.now.advanced(by: .seconds(20))
            while true {
                do {
                    let result = try await Task.detached {
                        try ControlClient.send(NodeRequest(arguments: [command]), directory: folder)
                    }.value
                    if let result, result.ok { return result }
                    if clock.now >= deadline { return result }
                } catch {
                    if clock.now >= deadline { throw error }
                }
                try await Task.sleep(for: .milliseconds(200))
            }
        }
        let ready = try await sendWithRetry("status")
        try #require(ready?.ok == true)

        let reply = try await sendWithRetry("pair")
        let text = try #require(reply?.text)
        #expect(text.contains(node.pairingCode))
        #expect(text.contains("47945"))
        #expect(text.contains(node.localIdentity.tlsFingerprint))

        let name = node.nodes[0].displayName
        // The port probe itself gives up after about a second, so retry it for a bounded time under load.
        let portDeadline = clock.now.advanced(by: .seconds(20))
        var occupant = await Task.detached { NodePort.occupant(of: 47945, timeoutSeconds: 1.0) }.value
        while occupant != .opsDeck(name: name) && clock.now < portDeadline {
            try await Task.sleep(for: .milliseconds(200))
            occupant = await Task.detached { NodePort.occupant(of: 47945, timeoutSeconds: 1.0) }.value
        }
        #expect(occupant == .opsDeck(name: name))

        server.stop()
        let after = try ControlClient.send(NodeRequest(arguments: ["status"]), directory: folder)
        #expect(after == nil)
    }

    @Test("The login agent is a per-user agent that restarts the node")
    func testLaunchAgent() throws {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        let agent = LaunchAgent(executable: home.appendingPathComponent("Applications/OpsDeck.app/Contents/MacOS/opsdeckctl"),
                                options: ["--port", "47999"], home: home)
        #expect(agent.plistURL.path == "/Users/someone/Library/LaunchAgents/com.opsdeck.node.plist")
        #expect(agent.locationProblem == nil)
        let plist = try #require(PropertyListSerialization.propertyList(from: agent.plist(), format: nil) as? [String: Any])
        #expect(plist["ProgramArguments"] as? [String] == [agent.executable.path, "serve", "--port", "47999"])
        #expect(plist["KeepAlive"] as? Bool == true)
        #expect(plist["RunAtLoad"] as? Bool == true)
        #expect(LaunchAgent(executable: URL(fileURLWithPath: "/Volumes/OpsDeck/OpsDeck.app/Contents/MacOS/opsdeckctl")).locationProblem != nil)
    }

    /// Links the window's own view model to a node that runs as another process.
    /// Set OPSDECK_LINK_TO to HOST:PORT:CODE and OPSDECK_LINK_STATE to a state folder.
    @Test("The windowed app's Add Mac form links a running headless node",
          .enabled(if: ProcessInfo.processInfo.environment["OPSDECK_LINK_TO"] != nil))
    func testWindowedLinkToRunningNode() async throws {
        let environment = ProcessInfo.processInfo.environment
        let target = try #require(environment["OPSDECK_LINK_TO"]).split(separator: ":").map(String.init)
        let folder = URL(fileURLWithPath: try #require(environment["OPSDECK_LINK_STATE"]), isDirectory: true)
        let vm = OpsDeckViewModel(stateDirectory: folder, preferredPort: 47946)
        defer { vm.stopTimers() }
        vm.pairHostInput = target[0]
        vm.pairPortInput = target[1]
        vm.pairCodeInput = target[2]
        await vm.submitPairMac()
        #expect(vm.pairErrorMessage == nil)
        try await Task.sleep(for: .seconds(7)) // two checks
        #expect(vm.nodes.count == 2)
        #expect(vm.onlineCount == 2)
    }

    @Test("A headless node's card is labeled headless on a linked Mac, a windowed node is not, and the label survives a relaunch")
    func testHeadlessCardLabel() async throws {
        let folders = [makeStateFolder(), makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        var desk = FleetNodeController(stateDirectory: folders[0], preferredPort: 47953)
        let headless = FleetNodeController(stateDirectory: folders[1], preferredPort: 47954, nodeKind: .headless)
        let windowed = FleetNodeController(stateDirectory: folders[2], preferredPort: 47955)
        let deskID = desk.localNodeID
        let headlessID = headless.localNodeID
        let windowedID = windowed.localNodeID
        try desk.start(enableBonjour: false)
        try headless.start(enableBonjour: false)
        try windowed.start(enableBonjour: false)
        defer {
            desk.stop()
            headless.stop()
            windowed.stop()
        }
        try await waitUntil { desk.isListening && headless.isListening && windowed.isListening }

        // The desk links the headless node; the windowed node links the desk, so the desk learns it from the other side.
        try await desk.link(host: "127.0.0.1", port: 47954, code: headless.pairingCode, expectedFingerprint: nil)
        try await windowed.link(host: "127.0.0.1", port: 47953, code: desk.pairingCode, expectedFingerprint: nil)
        try await waitUntil { desk.nodes.contains { $0.id == windowedID } }
        for _ in 0..<3 {
            await desk.checkFleet()
            await headless.checkFleet()
            await windowed.checkFleet()
        }
        try await waitUntil {
            desk.nodes.first { $0.id == headlessID }?.runsHeadless == true
                && desk.nodes.first { $0.id == windowedID }?.runsHeadless == false
        }

        #expect(desk.nodes.first { $0.id == headlessID }?.headlessLabel == "HEADLESS")
        #expect(desk.nodes.first { $0.id == windowedID }?.headlessLabel == nil)
        #expect(desk.nodes.first { $0.id == deskID }?.headlessLabel == nil) // this Mac runs the windowed app
        #expect(headless.nodes.first { $0.id == deskID }?.headlessLabel == nil)
        #expect(windowed.nodes.first { $0.id == deskID }?.headlessLabel == nil)
        // Link and held-role behavior is unchanged.
        #expect(desk.nodes.count == 3)
        #expect(desk.nodes.filter(\.isOnline).count == 3)
        #expect(desk.heldRoles.isEmpty)

        // Relaunch: the saved label is kept while the Macs are not checked yet.
        desk.stop()
        desk = FleetNodeController(stateDirectory: folders[0], preferredPort: 47953)
        #expect(desk.nodes.first { $0.id == headlessID }?.headlessLabel == "HEADLESS")
        #expect(desk.nodes.first { $0.id == windowedID }?.headlessLabel == nil)
    }

    @Test("Only a reported headless kind labels a card, and an older Mac that reports nothing keeps its last state")
    func testHeadlessFlagParsing() {
        #expect(FleetNode.headlessFlag(fromReported: "headless") == true)
        #expect(FleetNode.headlessFlag(fromReported: "windowed") == false)
        #expect(FleetNode.headlessFlag(fromReported: nil) == nil)
        #expect(FleetNode.headlessFlag(fromReported: "command") == nil)
        var node = peer("h", name: "H")
        #expect(node.headlessLabel == nil)
        node.runsHeadless = false
        #expect(node.headlessLabel == nil)
        node.runsHeadless = true
        #expect(node.headlessLabel == "HEADLESS")
    }
}
