import Foundation
import Darwin
import Testing
@testable import OpsDeckCore
@testable import OpsDeckLink
@testable import OpsDeckNode
@testable import OpsDeckRoles

/// Minimal loopback TCP listener that accepts sockets and never writes TLS bytes,
/// deterministically simulating a stalled / blackholed peer.
private final class SilentTCPListener: @unchecked Sendable {
    private var listenFD: Int32
    let port: UInt16
    private let lock = NSLock()
    private var acceptedFDs: [Int32] = []
    private var stopped = false

    init() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(fd, 8) == 0 else {
            close(fd)
            throw POSIXError(.EADDRINUSE)
        }
        var boundAddr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &len)
            }
        }
        self.listenFD = fd
        self.port = UInt16(bigEndian: boundAddr.sin_port)

        DispatchQueue.global(qos: .utility).async { [weak self] in
            while let self {
                let isStopped = self.lock.withLock { self.stopped }
                if isStopped { break }
                let listenFD = self.lock.withLock { self.listenFD }
                if listenFD < 0 { break }
                let client = accept(listenFD, nil, nil)
                if client < 0 { break }
                self.lock.withLock {
                    if self.stopped {
                        close(client)
                    } else {
                        self.acceptedFDs.append(client)
                    }
                }
            }
        }
    }

    /// Idempotent: the test calls stop(), and deinit calls it again.
    /// Each descriptor is closed once. After close, the stored fd is set to -1
    /// so a later stop cannot close a reused descriptor.
    func stop() {
        let (fds, fdToClose): ([Int32], Int32) = lock.withLock {
            stopped = true
            let list = acceptedFDs
            acceptedFDs = []
            let fd = listenFD
            listenFD = -1
            return (list, fd)
        }
        if fdToClose >= 0 {
            shutdown(fdToClose, SHUT_RDWR)
            close(fdToClose)
        }
        for fd in fds where fd >= 0 {
            shutdown(fd, SHUT_RDWR)
            close(fd)
        }
    }

    deinit { stop() }
}

@Suite("OpsDeck 2.0.3 connect timeout cancel, concurrent probing, sticky fallback & roster merge")
struct OpsDeckV203NetworkFallbackTests {

    @Test("(a) Timed-out connect() cancels NWConnection cleanly within its bound")
    func timedOutConnectCancelsConnectionWithinBound() async throws {
        let silent = try SilentTCPListener()
        defer { silent.stop() }

        let client = OpsDeckLinkService(identity: NodeIdentity(), preferredPort: UInt16.random(in: 49200...49400))
        let start = Date()
        var caughtTimeout = false
        do {
            let conn = try await client.connect(host: "127.0.0.1", port: silent.port, timeoutSeconds: 0.4)
            conn.cancel()
            Issue.record("Expected connect() to a silent TLS port to time out")
        } catch let err as OpsDeckPairingError {
            if case .timeout = err {
                caughtTimeout = true
            } else {
                Issue.record("Expected .timeout, got \(err)")
            }
        }
        let elapsed = Date().timeIntervalSince(start)
        #expect(caughtTimeout)
        #expect(elapsed >= 0.3 && elapsed < 2.0)
    }

    @Test("(b) Concurrent checkFleet() does not serialize behind stalled peers")
    @MainActor
    func concurrentCheckFleetDoesNotSerializeBehindStalledPeer() async throws {
        let silent1 = try SilentTCPListener()
        let silent2 = try SilentTCPListener()
        let silent3 = try SilentTCPListener()
        defer {
            silent1.stop()
            silent2.stop()
            silent3.stop()
        }

        let tmpDesk = FileManager.default.temporaryDirectory.appendingPathComponent("opsdeck-203-desk-\(UUID().uuidString)", isDirectory: true)
        let tmpLive = FileManager.default.temporaryDirectory.appendingPathComponent("opsdeck-203-live-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: tmpDesk)
            try? FileManager.default.removeItem(at: tmpLive)
        }

        let basePort = UInt16.random(in: 49410...49600)
        let livePeer = FleetNodeController(stateDirectory: tmpLive, preferredPort: basePort + 1)
        try livePeer.start(enableBonjour: false)
        defer { livePeer.stop() }
        for _ in 0..<25 where !livePeer.isListening {
            try? await Task.sleep(for: .milliseconds(50))
        }
        #expect(livePeer.isListening)

        // Pre-seed desk's persisted fleet with 2 stalled peers BEFORE the live peer.
        let deskStore = FleetPersistenceStore(directoryURL: tmpDesk)
        var saved = deskStore.load()
        let stalledA = FleetNode(
            id: "stalled-peer-a",
            displayName: "Stalled Mac A",
            chipName: "Apple M1",
            memoryTotalGB: 16,
            hostAddress: "127.0.0.1",
            port: silent1.port,
            tlsFingerprint: "deadbeef01",
            publicKeyBase64: NodeIdentity().publicKeyBase64,
            reachability: .checking
        )
        let stalledB = FleetNode(
            id: "stalled-peer-b",
            displayName: "Stalled Mac B",
            chipName: "Apple M1",
            memoryTotalGB: 16,
            hostAddress: "127.0.0.1",
            port: silent2.port,
            tlsFingerprint: "deadbeef02",
            publicKeyBase64: NodeIdentity().publicKeyBase64,
            reachability: .checking
        )
        let stalledC = FleetNode(
            id: "stalled-peer-c",
            displayName: "Stalled Mac C",
            chipName: "Apple M1",
            memoryTotalGB: 16,
            hostAddress: "127.0.0.1",
            port: silent3.port,
            tlsFingerprint: "deadbeef03",
            publicKeyBase64: NodeIdentity().publicKeyBase64,
            reachability: .checking
        )
        saved.peers = [
            PersistedPeerRecord(node: stalledA, fleetPSK: saved.fleetPSK),
            PersistedPeerRecord(node: stalledB, fleetPSK: saved.fleetPSK),
            PersistedPeerRecord(node: stalledC, fleetPSK: saved.fleetPSK)
        ]
        try deskStore.save(saved)

        let desk = FleetNodeController(stateDirectory: tmpDesk, preferredPort: basePort)
        // Saved peers start in .checking rather than false .unavailable
        #expect(desk.nodes.first(where: { $0.id == "stalled-peer-a" })?.reachability == .checking)

        try desk.start(enableBonjour: false)
        defer { desk.stop() }
        for _ in 0..<25 where !desk.isListening {
            try? await Task.sleep(for: .milliseconds(50))
        }

        try await desk.link(host: "127.0.0.1", port: livePeer.listeningPort, code: livePeer.pairingCode, expectedFingerprint: nil)

        let start = Date()
        await desk.checkFleet()
        let elapsed = Date().timeIntervalSince(start)

        // Three stalled loopback peers each wait out the 3.0 s probe timeout.
        // Serialized probing would take at least 9.0 s; concurrent probing finishes near one timeout.
        // 7.5 s leaves headroom under CPU load while still failing a serialized probe.
        print("OPSDECK_203_CONCURRENT elapsed=\(String(format: "%.3f", elapsed))")
        #expect(elapsed < 7.5)
        let updatedLive = desk.nodes.first(where: { $0.id == livePeer.localNodeID })
        #expect(updatedLive?.isOnline == true)
    }

    @Test("(c) Automatic fallback from dead primary to working secondary succeeds and becomes sticky")
    func fallbackFromDeadPrimaryToWorkingSecondaryBecomesSticky() async throws {
        let serverIdentity = NodeIdentity()
        let clientIdentity = NodeIdentity()
        let psk = "opsdeck-203-fallback-psk"

        let port = UInt16.random(in: 49610...49750)
        let server = OpsDeckLinkService(identity: serverIdentity, preferredPort: port, fleetPSK: psk)
        server.telemetryProvider = { NodeTelemetrySnapshot(cpuPercent: 14, ramUsedGB: 6, ramTotalGB: 16) }
        try server.start(enableBonjour: false)
        defer { server.stop() }

        let client = OpsDeckLinkService(identity: clientIdentity, preferredPort: port + 1, fleetPSK: psk)
        try client.start(enableBonjour: false)
        defer { client.stop() }

        for _ in 0..<25 where !(server.isListening && client.isListening) {
            try? await Task.sleep(for: .milliseconds(50))
        }

        // Primary address is RFC 5737 TEST-NET-2 (unreachable); alternate is working loopback 127.0.0.1.
        let peer = FleetNode(
            id: serverIdentity.nodeID,
            displayName: "Fallback Target",
            chipName: "Apple M1",
            memoryTotalGB: 16,
            hostAddress: "198.51.100.1",
            alternateAddresses: ["127.0.0.1"],
            port: server.listeningPort,
            tlsFingerprint: serverIdentity.tlsFingerprint,
            publicKeyBase64: serverIdentity.publicKeyBase64
        )

        let first = try await client.probePeerStatus(node: peer, timeoutSeconds: 0.7)
        #expect(first.resolvedHost == "127.0.0.1")
        #expect(first.resolvedPort == server.listeningPort)
        #expect(client.stickyEndpoint(for: peer.id)?.host == "127.0.0.1")

        // Subsequent candidate list puts the sticky working secondary first.
        let candidates = client.candidateEndpoints(for: peer)
        #expect(candidates.first?.host == "127.0.0.1")

        // Second probe uses the sticky working endpoint directly (no dead-primary timeout).
        let secondStart = Date()
        let second = try await client.probePeerStatus(node: peer, timeoutSeconds: 2.0)
        let secondElapsed = Date().timeIntervalSince(secondStart)
        #expect(second.resolvedHost == "127.0.0.1")
        #expect(secondElapsed < 0.6)
    }

    @Test("(d) FleetRoster.merge() preserves locally working address over stale remote address")
    func rosterMergePreservesLocallyWorkingAddress() {
        let localID = "local-workstation"
        let peerID = "peer-laptop"

        let localNode = FleetNode(
            id: localID,
            displayName: "Desk Main",
            chipName: "Apple M2",
            memoryTotalGB: 32,
            hostAddress: "127.0.0.1",
            isLocal: true,
            reachability: .online
        )
        let localPeer = FleetNode(
            id: peerID,
            displayName: "Desk Laptop",
            chipName: "Apple M1",
            memoryTotalGB: 16,
            hostAddress: "10.0.1.50",
            alternateAddresses: [],
            port: 47921,
            tlsFingerprint: "fp-peer",
            publicKeyBase64: "pk-peer",
            isLocal: false,
            reachability: .unavailable
        )

        // Remote roster advertises a stale Thunderbolt link-local address for the same peer.
        let remoteMember = RosterMemberEntry(
            nodeID: peerID,
            displayName: "Desk Laptop",
            chipName: "Apple M1",
            memoryTotalGB: 16,
            hostAddress: "169.254.10.99",
            alternateAddresses: ["10.0.1.51", "127.0.0.1"],
            port: 47921,
            linkType: .thunderbolt,
            tlsFingerprint: "fp-peer",
            publicKeyBase64: "pk-peer"
        )
        let remoteRoster = FleetRosterSnapshot(
            fleetEpoch: 2,
            members: [remoteMember],
            unenrolledIDs: [],
            rolePlan: RolePlanSnapshot()
        )

        let merged = FleetRosterCoordinator.merge(
            remote: remoteRoster,
            localNodeID: localID,
            currentNodes: [localNode, localPeer],
            currentUnenrolled: [],
            currentRolePlan: RolePlanSnapshot(),
            currentEpoch: 1
        )

        let mergedPeer = merged.nodes.first(where: { $0.id == peerID })
        #expect(mergedPeer?.hostAddress == "10.0.1.50")
        #expect(mergedPeer?.alternateAddresses.contains("169.254.10.99") == true)
        #expect(mergedPeer?.alternateAddresses.contains("10.0.1.51") == true)
        #expect(mergedPeer?.alternateAddresses.contains("127.0.0.1") == false)
    }
}
