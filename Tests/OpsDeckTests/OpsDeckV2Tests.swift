import Foundation
import Testing
import SystemConfiguration
@testable import OpsDeckCore
@testable import OpsDeckLink
@testable import OpsDeckTelemetry
@testable import OpsDeckNode
@testable import OpsDeckUI

@Suite("OpsDeck 2.0.0 Transport, Headless, Doctor & Protocol v2 Tests")
struct OpsDeckV2Tests {

    @Test("InterfaceClassifier classifies Ethernet, Wi-Fi, Thunderbolt Bridge, VPN utun, and non-TB bridges accurately")
    func interfaceClassifierHardwareAccuracy() {
        let studioMap: [String: HardwareInterfaceDescriptor] = [
            "en0": HardwareInterfaceDescriptor(bsdName: "en0", interfaceType: kSCNetworkInterfaceTypeEthernet as String, displayName: "Ethernet"),
            "en1": HardwareInterfaceDescriptor(bsdName: "en1", interfaceType: kSCNetworkInterfaceTypeIEEE80211 as String, displayName: "Wi-Fi"),
            "bridge0": HardwareInterfaceDescriptor(bsdName: "bridge0", interfaceType: "Bridge", displayName: "Thunderbolt Bridge"),
            "bridge100": HardwareInterfaceDescriptor(bsdName: "bridge100", interfaceType: "Bridge", displayName: "Bridge 100")
        ]

        // en0 must NOT be hardcoded to .wifi (Mac Studio / mini have built-in Ethernet on en0)
        #expect(InterfaceClassifier.classify(interfaceName: "en0", hardwareMap: studioMap) == .ethernet)
        #expect(InterfaceClassifier.classify(interfaceName: "en1", hardwareMap: studioMap) == .wifi)
        // Thunderbolt Bridge is .thunderbolt ONLY when hardware display name identifies Thunderbolt
        #expect(InterfaceClassifier.classify(interfaceName: "bridge0", hardwareMap: studioMap) == .thunderbolt)
        // Non-Thunderbolt bridges (VM/Docker/ICS) must NOT be classified as .thunderbolt
        #expect(InterfaceClassifier.classify(interfaceName: "bridge100", hardwareMap: studioMap) == .unknown)
        #expect(InterfaceClassifier.classify(interfaceName: "bridge0", hardwareMap: [:]) == .unknown)
        #expect(InterfaceClassifier.classify(interfaceName: "bridge100", hardwareMap: [:]) == .unknown)
        // Tailscale / WireGuard / VPN tunnels
        #expect(InterfaceClassifier.classify(interfaceName: "utun4", hardwareMap: studioMap) == .vpn)
        #expect(InterfaceClassifier.classify(interfaceName: "lo0", hardwareMap: studioMap) == .loopback)
    }

    @Test("LaunchDaemon generates valid reboot-safe XML plist without root")
    func launchDaemonPlistGeneration() throws {
        let exec = URL(fileURLWithPath: "/Applications/OpsDeck.app/Contents/MacOS/opsdeckctl")
        let home = URL(fileURLWithPath: "/Users/operator", isDirectory: true)
        let daemon = LaunchDaemon(executable: exec, userName: "operator", homeDirectory: home, options: ["--port", "47921"])

        let data = try daemon.plist()
        let obj = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        #expect(obj?["Label"] as? String == "com.opsdeck.node")
        #expect(obj?["UserName"] as? String == "operator")
        #expect(obj?["WorkingDirectory"] as? String == "/Users/operator")
        #expect(obj?["RunAtLoad"] as? Bool == true)
        #expect(obj?["KeepAlive"] as? Bool == true)
        #expect(obj?["ProgramArguments"] as? [String] == [exec.path, "serve", "--port", "47921"])
        let env = obj?["EnvironmentVariables"] as? [String: String]
        #expect(env?["HOME"] == "/Users/operator")
        #expect(LaunchDaemon.firewallAllowCommand().contains("socketfilterfw"))
        #expect(LaunchDaemon.installCommand().contains("daemon install"))
    }

    @Test("NodeDoctor runs read-only local checks cleanly")
    func nodeDoctorDiagnostics() {
        let report = NodeDoctor.run(port: 47921)
        let names = Set(report.checks.map(\.name))
        #expect(names.contains("Code Signature"))
        #expect(names.contains("Listener (TCP 47921)"))
        #expect(names.contains("Application Firewall"))
        #expect(names.contains("Headless Auto-Start"))
        #expect(names.contains("Network Interfaces"))
        #expect(report.formattedText.contains("OpsDeck Doctor"))
    }

    @Test("Unprivileged DetailTelemetryCollector samples CPU, GPU, Memory, Disks, Network, and Processes without root")
    func unprivilegedDetailTelemetrySample() {
        let collector = DetailTelemetryCollector()
        _ = collector.sample(nodeID: "test-local")
        let snap = collector.sample(nodeID: "test-local", remoteProcessControlAllowed: false)

        #expect(snap.protocolVersion == 2)
        #expect(snap.nodeID == "test-local")
        #expect(!snap.cpu.perCore.isEmpty)
        #expect(snap.cpu.uptimeSeconds > 0)
        #expect(snap.gpu.vramTotalGB > 0)
        #expect(snap.memory.totalGB >= 4)
        #expect(!snap.disks.isEmpty)
        #expect(!snap.processes.isEmpty)
        #expect(snap.remoteProcessControlAllowed == false)
    }

    @Test("Protocol v2 signed detail telemetry envelope round-trips and verifies")
    func protocolV2SignedEnvelopeRoundTrip() throws {
        let id = NodeIdentity()
        let snap = DetailTelemetryCollector().sample(nodeID: id.nodeID)
        let signed = try id.sign(snap)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(signed)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(SignedStatusEnvelope<NodeDetailTelemetrySnapshot>.self, from: data)

        #expect(decoded.verify(expectedFingerprint: id.tlsFingerprint))
        #expect(decoded.payload.protocolVersion == 2)
        #expect(decoded.payload.nodeID == id.nodeID)
    }

    @Test("Protocol v2 live two-node TLS detail telemetry & remote process read-only policy")
    @MainActor
    func liveTwoNodeDetailTelemetryAndRemoteProcessPolicy() async throws {
        let tmpA = FileManager.default.temporaryDirectory.appendingPathComponent("opsdeck-v2-a-\(UUID().uuidString)", isDirectory: true)
        let tmpB = FileManager.default.temporaryDirectory.appendingPathComponent("opsdeck-v2-b-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: tmpA)
            try? FileManager.default.removeItem(at: tmpB)
        }

        let portA: UInt16 = UInt16.random(in: 48200...49000)
        let portB: UInt16 = portA + 1

        let nodeA = FleetNodeController(stateDirectory: tmpA, preferredPort: portA)
        let nodeB = FleetNodeController(stateDirectory: tmpB, preferredPort: portB)
        try nodeA.start(enableBonjour: false)
        try nodeB.start(enableBonjour: false)
        defer {
            nodeA.stop()
            nodeB.stop()
        }

        // Wait until both listeners have bound before pairing. Under load the previous 2.5 s cap could expire early.
        for _ in 0..<80 where !(nodeA.isListening && nodeB.isListening) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        #expect(nodeA.isListening)
        #expect(nodeB.isListening)

        try await nodeA.link(host: "127.0.0.1", port: nodeB.listeningPort, code: nodeB.pairingCode, expectedFingerprint: nil)

        // 1. On-demand detail telemetry over pinned implicit TLS succeeds
        let fetched = await nodeA.requestDetailTelemetry(for: nodeB.localNodeID)
        switch fetched {
        case .snapshot(let snap):
            #expect(snap.protocolVersion == 2)
            #expect(snap.nodeID == nodeB.localNodeID)
            #expect(snap.remoteProcessControlAllowed == false)
            #expect(!snap.processes.isEmpty)
        default:
            Issue.record("Expected live Protocol v2 snapshot from paired peer, got \(fetched)")
        }

        // 2. Remote process policy: read-only by default (MUST reject)
        let denied = await nodeA.performProcessAction(pid: 999999, signal: .terminate, on: nodeB.localNodeID)
        #expect(denied.accepted == false)
        #expect((denied.reason ?? "").lowercased().contains("read-only"))

        // 3. Even when opted in, system PID <= 1 and self PID are rejected.
        // A transient connect timeout under load is retried; a real policy rejection is not.
        nodeB.setAllowRemoteProcessControl(true)
        var deniedInit = await nodeA.performProcessAction(pid: 1, signal: .terminate, on: nodeB.localNodeID)
        for _ in 0..<3 where (deniedInit.reason ?? "").lowercased().contains("timed out") {
            try? await Task.sleep(for: .milliseconds(250))
            deniedInit = await nodeA.performProcessAction(pid: 1, signal: .terminate, on: nodeB.localNodeID)
        }
        #expect(deniedInit.accepted == false)
        #expect((deniedInit.reason ?? "").lowercased().contains("system pid"))
    }

    @Test("On-demand inspector lifecycle in ViewModel opens and closes cleanly")
    @MainActor
    func inspectorLifecycle() {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("opsdeck-v2-ui-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let vm = OpsDeckViewModel(useFixture: true, stateDirectory: tmp, assistant: .init(findModel: { nil }, isEnabled: false))
        guard let first = vm.nodes.first else {
            Issue.record("Expected fixture node")
            return
        }
        vm.openInspector(for: first.id)
        #expect(vm.inspectedNodeID == first.id)
        #expect(vm.inspectorSnapshot?.nodeID == first.id)
        #expect(!vm.inspectorCPUHistory.isEmpty)

        vm.setInspectorRefresh(.ms500)
        #expect(vm.inspectorRefreshInterval == .ms500)

        vm.closeInspector()
        #expect(vm.inspectedNodeID == nil)
    }
}
