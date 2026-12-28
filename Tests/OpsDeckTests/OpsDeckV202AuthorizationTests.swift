import Foundation
import Testing
@testable import OpsDeckCore
@testable import OpsDeckLink

@Suite("OpsDeck 2.0.2 pinned-peer detail telemetry authorization")
struct OpsDeckV202AuthorizationTests {

    private func largeSnapshot(nodeID: String) -> (NodeDetailTelemetrySnapshot, [ProcessEntry], Int) {
        var processes: [ProcessEntry] = []
        for i in 0..<180 {
            processes.append(ProcessEntry(
                pid: Int32(2000 + i),
                parentPID: 1,
                program: "proc-\(i)",
                command: "/usr/bin/regression-process-\(i) --label " + String(repeating: "payload", count: 48),
                threads: Int32(2 + (i % 7)),
                user: "tester",
                memoryMB: Double(10 + i),
                cpuPercent: Double(i % 40)
            ))
        }
        let snapshot = NodeDetailTelemetrySnapshot(
            nodeID: nodeID,
            cpu: CPUDetailSnapshot(totalPercent: 18.5, chipName: "Apple M1"),
            processes: processes,
            remoteProcessControlAllowed: false
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let bytes = (try? encoder.encode(snapshot).count) ?? 0
        return (snapshot, processes, bytes)
    }

    private func peer(for identity: NodeIdentity, port: UInt16) -> FleetNode {
        FleetNode(
            id: identity.nodeID,
            displayName: "Loopback Peer",
            chipName: "Apple M1",
            memoryTotalGB: 16,
            hostAddress: "127.0.0.1",
            port: port,
            tlsFingerprint: identity.tlsFingerprint,
            publicKeyBase64: identity.publicKeyBase64
        )
    }

    @Test("detailTelemetryAuthorizedByPinnedPeerDespiteMismatchedPSK")
    func detailTelemetryAuthorizedByPinnedPeerDespiteMismatchedPSK() async throws {
        let serverIdentity = NodeIdentity()
        let clientIdentity = NodeIdentity()
        let (snapshot, processes, snapshotBytes) = largeSnapshot(nodeID: serverIdentity.nodeID)
        #expect(snapshotBytes > 80_000)
        #expect(processes.count == 180)

        let port: UInt16 = UInt16.random(in: 49100...49600)
        let server = OpsDeckLinkService(
            identity: serverIdentity,
            preferredPort: port,
            fleetPSK: "server-fleet-psk-202"
        )
        server.detailTelemetryProvider = { snapshot }
        let pinned = clientIdentity.publicKeyBase64
        server.knownPeerPublicKeysProvider = { [pinned] }
        try server.start(enableBonjour: false)
        defer { server.stop() }

        let client = OpsDeckLinkService(
            identity: clientIdentity,
            preferredPort: port + 1,
            fleetPSK: "client-stale-fleet-psk-202"
        )
        try client.start(enableBonjour: false)
        defer { client.stop() }

        for _ in 0..<30 where !(server.isListening && client.isListening) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        #expect(server.isListening)
        #expect(server.fleetPSK != client.fleetPSK)

        let result = await client.requestDetailTelemetry(
            from: peer(for: serverIdentity, port: server.listeningPort),
            timeoutSeconds: 8
        )
        switch result {
        case .snapshot(let got):
            #expect(got.processes.count == 180)
            #expect(got.processes == processes)
            #expect(got.nodeID == serverIdentity.nodeID)
            #expect(got.protocolVersion == 2)
            #expect(got.cpu.totalPercent == 18.5)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let returnedBytes = try encoder.encode(got).count
            #expect(returnedBytes > 80_000)
            let signed = try serverIdentity.sign(got)
            #expect(signed.verify(expectedFingerprint: serverIdentity.tlsFingerprint))
            print("OPSDECK_202_PINNED snapshotBytes=\(snapshotBytes) returnedBytes=\(returnedBytes) processes=\(got.processes.count)")
        case .unsupportedPeer(let msg):
            Issue.record("Pinned paired peer was misreported as unsupported: \(msg)")
        case .unavailable(let msg):
            Issue.record("Pinned paired peer with mismatched PSK was rejected: \(msg)")
        }
    }

    @Test("detailTelemetryRejectsUnknownPeerWithMismatchedPSK")
    func detailTelemetryRejectsUnknownPeerWithMismatchedPSK() async throws {
        let serverIdentity = NodeIdentity()
        let strangerIdentity = NodeIdentity()
        let (snapshot, _, _) = largeSnapshot(nodeID: serverIdentity.nodeID)

        let port: UInt16 = UInt16.random(in: 49610...49900)
        let server = OpsDeckLinkService(
            identity: serverIdentity,
            preferredPort: port,
            fleetPSK: "server-fleet-psk-202"
        )
        server.detailTelemetryProvider = { snapshot }
        server.knownPeerPublicKeysProvider = { [] }
        try server.start(enableBonjour: false)
        defer { server.stop() }

        let stranger = OpsDeckLinkService(
            identity: strangerIdentity,
            preferredPort: port + 1,
            fleetPSK: "stranger-fleet-psk-202"
        )
        try stranger.start(enableBonjour: false)
        defer { stranger.stop() }

        for _ in 0..<30 where !(server.isListening && stranger.isListening) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        #expect(server.isListening)

        let result = await stranger.requestDetailTelemetry(
            from: peer(for: serverIdentity, port: server.listeningPort),
            timeoutSeconds: 8
        )
        switch result {
        case .unavailable(let msg):
            #expect(msg.contains("Detailed telemetry unavailable") || msg.lowercased().contains("rejected"))
            #expect(!msg.contains("Update "))
            print("OPSDECK_202_UNKNOWN unavailable=\(msg)")
        case .unsupportedPeer(let msg):
            Issue.record("pairRejected was mislabeled as an old peer: \(msg)")
        case .snapshot:
            Issue.record("Unknown peer with mismatched PSK received detailed telemetry")
        }
    }
}
