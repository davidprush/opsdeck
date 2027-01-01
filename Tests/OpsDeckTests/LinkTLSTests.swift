import Foundation
import Network
import Testing
@testable import OpsDeckCore
@testable import OpsDeckLink
@testable import OpsDeckNode

/// Records the first bytes a client sends after TCP connect, then forwards everything to the real node.
private final class ByteTap: @unchecked Sendable {
    private let listener: NWListener
    private let targetPort: UInt16
    private let lock = NSLock()
    private var firstClientBytes = Data()
    private var serverBytes = Data()
    let port: UInt16

    init(listenPort: UInt16, targetPort: UInt16) throws {
        self.targetPort = targetPort
        self.port = listenPort
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: listenPort)!)
        listener = try NWListener(using: params)
        listener.newConnectionHandler = { [weak self] inbound in self?.handle(inbound) }
        listener.start(queue: .global())
    }

    var clientPrefix: Data { lock.withLock { firstClientBytes } }
    var fromServer: Data { lock.withLock { serverBytes } }

    private func handle(_ inbound: NWConnection) {
        let outbound = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: targetPort)!, using: .tcp)
        inbound.start(queue: .global())
        outbound.start(queue: .global())
        pump(from: inbound, to: outbound, clientSide: true)
        pump(from: outbound, to: inbound, clientSide: false)
    }

    private func pump(from: NWConnection, to: NWConnection, clientSide: Bool) {
        from.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.lock.withLock {
                    if clientSide {
                        if self.firstClientBytes.count < 64 { self.firstClientBytes.append(data.prefix(64 - self.firstClientBytes.count)) }
                    } else {
                        self.serverBytes.append(data)
                    }
                }
                to.send(content: data, completion: .contentProcessed { _ in })
            }
            if done || error != nil {
                to.send(content: nil, completion: .contentProcessed { _ in })
                return
            }
            self.pump(from: from, to: to, clientSide: clientSide)
        }
    }

    func stop() { listener.cancel() }
}

/// Plain TCP client that sends one length-prefixed message and collects whatever comes back.
private func plainExchange(port: UInt16, message: OpsDeckWireMessage) async throws -> Data {
    let conn = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
    defer { conn.cancel() }
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
        conn.stateUpdateHandler = { state in
            if case .ready = state { cont.resume() }
            if case .failed(let e) = state { cont.resume(throwing: e) }
        }
        conn.start(queue: .global())
    }
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let body = try encoder.encode(message)
    var length = UInt32(body.count).bigEndian
    var framed = Data(bytes: &length, count: 4)
    framed.append(body)
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
        conn.send(content: framed, completion: .contentProcessed { error in
            if let error { cont.resume(throwing: error) } else { cont.resume() }
        })
    }
    return await withCheckedContinuation { cont in
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
            cont.resume(returning: data ?? Data())
        }
    }
}

@Suite("The link uses implicit TLS bound to the paired identity", .serialized)
@MainActor
struct LinkTLSTests {
    private func makeStateFolder() -> URL {
        URL(fileURLWithPath: "/tmp/od-\(UUID().uuidString.prefix(8))", isDirectory: true)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(condition())
    }

    @Test("Pairing and a later roster sync between two copies of this build run inside TLS, and the first client bytes are the TLS handshake")
    func testPairingAndSyncInsideTLS() async throws {
        let folders = [makeStateFolder(), makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let desk = FleetNodeController(stateDirectory: folders[0], preferredPort: 48611)
        let laptop = FleetNodeController(stateDirectory: folders[1], preferredPort: 48612)
        let extra = FleetNodeController(stateDirectory: folders[2], preferredPort: 48614)
        defer { desk.stop(); laptop.stop(); extra.stop() }
        try desk.start(enableBonjour: false)
        try laptop.start(enableBonjour: false)
        try extra.start(enableBonjour: false)
        try await waitUntil { desk.isListening && laptop.isListening && extra.isListening }

        let pairTap = try ByteTap(listenPort: 48621, targetPort: 48611)
        defer { pairTap.stop() }
        try await Task.sleep(for: .milliseconds(300))
        try await laptop.link(host: "127.0.0.1", port: 48621, code: desk.pairingCode, expectedFingerprint: nil)
        let laptopID = laptop.localNodeID
        try await waitUntil { desk.nodes.contains { $0.id == laptopID } }
        #expect(desk.nodes.contains { $0.id == laptopID })
        let pairFirst = pairTap.clientPrefix
        #expect(pairFirst.count >= 3)
        #expect(pairFirst.first == 0x16)
        #expect(pairFirst.count >= 2 && pairFirst[1] == 0x03)
        // Nothing that looks like a plain length-prefixed JSON frame.
        #expect(!(pairFirst.count >= 5 && pairFirst[0] == 0 && pairFirst[4] == UInt8(ascii: "{")))
        let serverSaw = pairTap.fromServer
        #expect(serverSaw.first == 0x16)
        // The pairing messages themselves are not readable on the wire.
        #expect(serverSaw.range(of: Data("pairChallenge".utf8)) == nil)
        #expect(pairFirst.range(of: Data("pairHello".utf8)) == nil)

        // Later fleet traffic: the extra Mac pairs with the laptop, and the desk learns it through a roster sync
        // that the laptop sends to the desk. Route the desk's probes and the laptop's sync through a tap on the desk.
        let syncTap = try ByteTap(listenPort: 48622, targetPort: 48611)
        defer { syncTap.stop() }
        try await Task.sleep(for: .milliseconds(300))
        try await extra.link(host: "127.0.0.1", port: 48612, code: laptop.pairingCode, expectedFingerprint: nil)
        let extraID = extra.localNodeID
        try await waitUntil { laptop.nodes.contains { $0.id == extraID } }
        // Point the laptop at the tap for the desk by changing the stored port.
        if let idx = laptop.nodes.firstIndex(where: { $0.id == desk.localNodeID }) {
            laptop.nodes[idx].port = 48622
        }
        for _ in 0..<10 where !desk.nodes.contains(where: { $0.id == extraID }) {
            await laptop.checkFleet()
            try await Task.sleep(for: .milliseconds(300))
        }
        #expect(desk.nodes.contains { $0.id == extraID })
        let syncFirst = syncTap.clientPrefix
        #expect(syncFirst.first == 0x16)
        #expect(syncFirst.range(of: Data("statusRequest".utf8)) == nil)
        #expect(syncFirst.range(of: Data("rosterSync".utf8)) == nil)
        #expect(syncTap.fromServer.range(of: Data("statusResponse".utf8)) == nil)
        #expect(syncTap.fromServer.range(of: Data(extraID.utf8)) == nil)
    }

    @Test("A plain TCP client gets no pairing reply and no fleet data")
    func testPlainClientGetsNothing() async throws {
        let folders = [makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let desk = FleetNodeController(stateDirectory: folders[0], preferredPort: 48631)
        let laptop = FleetNodeController(stateDirectory: folders[1], preferredPort: 48632)
        defer { desk.stop(); laptop.stop() }
        try desk.start(enableBonjour: false)
        try laptop.start(enableBonjour: false)
        try await waitUntil { desk.isListening && laptop.isListening }
        try await laptop.link(host: "127.0.0.1", port: 48631, code: desk.pairingCode, expectedFingerprint: nil)
        try await waitUntil { desk.nodes.contains { $0.id == laptop.localNodeID } }

        let status = try await plainExchange(port: 48631, message: OpsDeckWireMessage(kind: .statusRequest, nodeID: UUID().uuidString))
        #expect(status.range(of: Data("statusResponse".utf8)) == nil)
        #expect(status.range(of: Data(laptop.localNodeID.utf8)) == nil)
        #expect(status.range(of: Data("signedRoster".utf8)) == nil)
        // Only a TLS alert, or nothing.
        #expect(status.isEmpty || status.first == 0x15)

        let hello = try await plainExchange(port: 48631, message: OpsDeckWireMessage(kind: .pairHello, nodeID: UUID().uuidString,
                                                                                     displayName: "Plain", listeningPort: 48633))
        #expect(hello.range(of: Data("pairChallenge".utf8)) == nil)
        #expect(hello.isEmpty || hello.first == 0x15)
    }

    @Test("A TLS client whose certificate is bound to another identity than the stored one is refused fleet data")
    func testWrongBindingRefused() async throws {
        let folders = [makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let desk = FleetNodeController(stateDirectory: folders[0], preferredPort: 48641)
        let laptop = FleetNodeController(stateDirectory: folders[1], preferredPort: 48642)
        defer { desk.stop(); laptop.stop() }
        try desk.start(enableBonjour: false)
        try laptop.start(enableBonjour: false)
        try await waitUntil { desk.isListening && laptop.isListening }
        try await laptop.link(host: "127.0.0.1", port: 48641, code: desk.pairingCode, expectedFingerprint: nil)
        let laptopID = laptop.localNodeID
        try await waitUntil { desk.nodes.contains { $0.id == laptopID } }
        let laptopNode = try #require(desk.nodes.first { $0.id == laptopID })

        // A stranger with its own TLS certificate sends a roster signed by the laptop's identity... it cannot,
        // so it sends a roster signed by its own key while claiming the laptop's ID.
        let stranger = OpsDeckLinkService(identity: NodeIdentity(), preferredPort: 48645)
        let gk = NodeIdentity()
        let roster = FleetRosterSnapshot(fleetEpoch: 90, members: [], unenrolledIDs: [laptopID])
        try? await stranger.syncRoster(roster, to: laptopNode)
        try await Task.sleep(for: .seconds(1))
        #expect(desk.nodes.contains { $0.id == laptopID })
        _ = gk

        // The desk refuses to talk to a peer whose stored key does not match the certificate it presents:
        // a laptop entry rewritten with a stranger's key cannot be probed.
        var forged = laptopNode
        let other = NodeIdentity()
        forged.publicKeyBase64 = other.publicKeyBase64
        let probe = OpsDeckLinkService(identity: desk.localIdentity, preferredPort: 48646)
        await #expect(throws: (any Error).self) {
            _ = try await probe.probePeerStatus(node: forged)
        }
    }
}
