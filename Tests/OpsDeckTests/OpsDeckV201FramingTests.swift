import Foundation
import Testing
@testable import OpsDeckCore
@testable import OpsDeckLink

@Suite("OpsDeck 2.0.1 large detail-telemetry TLS framing")
struct OpsDeckV201FramingTests {

    @Test("Large (>80 KB, 150+ processes) detail telemetry survives loopback TLS chunking")
    func largeDetailTelemetryOverLoopbackTLS() async throws {
        let psk = "regression-fleet-psk-201"
        let serverIdentity = NodeIdentity()
        let clientIdentity = NodeIdentity()

        var processes: [ProcessEntry] = []
        for i in 0..<180 {
            processes.append(ProcessEntry(
                pid: Int32(1000 + i),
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
            nodeID: serverIdentity.nodeID,
            cpu: CPUDetailSnapshot(totalPercent: 12.5, chipName: "Apple M1"),
            processes: processes,
            remoteProcessControlAllowed: false
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let snapshotBytes = try encoder.encode(snapshot).count
        #expect(snapshotBytes > 80_000)
        #expect(processes.count >= 150)

        let port: UInt16 = UInt16.random(in: 49100...49800)
        let server = OpsDeckLinkService(
            identity: serverIdentity,
            preferredPort: port,
            fleetPSK: psk
        )
        server.detailTelemetryProvider = { snapshot }
        try server.start(enableBonjour: false)
        defer { server.stop() }

        let client = OpsDeckLinkService(
            identity: clientIdentity,
            preferredPort: port + 1,
            fleetPSK: psk
        )
        try client.start(enableBonjour: false)
        defer { client.stop() }

        for _ in 0..<30 where !(server.isListening && client.isListening) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        #expect(server.isListening)

        let peer = FleetNode(
            id: serverIdentity.nodeID,
            displayName: "Loopback Peer",
            chipName: "Apple M1",
            memoryTotalGB: 16,
            hostAddress: "127.0.0.1",
            port: server.listeningPort,
            tlsFingerprint: serverIdentity.tlsFingerprint,
            publicKeyBase64: serverIdentity.publicKeyBase64
        )

        var lastCount = 0
        for attempt in 1...5 {
            let result = await client.requestDetailTelemetry(from: peer, timeoutSeconds: 8)
            switch result {
            case .snapshot(let got):
                #expect(got.processes.count == 180)
                #expect(got.processes == processes)
                #expect(got.nodeID == serverIdentity.nodeID)
                #expect(got.protocolVersion == 2)
                #expect(got.cpu.totalPercent == 12.5)
                lastCount = got.processes.count
            case .unsupportedPeer(let msg):
                Issue.record("Attempt \(attempt) misreported large frame as unsupported peer: \(msg)")
            case .unavailable(let msg):
                Issue.record("Attempt \(attempt) failed to transfer large detail telemetry: \(msg)")
            }
        }
        #expect(lastCount == 180)

        let wire = OpsDeckWireMessage(
            kind: .detailTelemetryResponse,
            nodeID: serverIdentity.nodeID,
            signedDetailTelemetry: try serverIdentity.sign(snapshot)
        )
        let wireBytes = try encoder.encode(wire).count
        #expect(wireBytes > 80_000)
        print("OPSDECK_201_REGRESSION snapshotBytes=\(snapshotBytes) wireBytes=\(wireBytes) processes=\(processes.count)")
        guard let env = wire.signedDetailTelemetry else {
            Issue.record("Missing signed detail telemetry")
            return
        }
        #expect(env.verify(expectedFingerprint: serverIdentity.tlsFingerprint))
    }
}
