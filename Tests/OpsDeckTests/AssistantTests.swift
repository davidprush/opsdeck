import Testing
import Foundation
@testable import OpsDeckCore
@testable import OpsDeckRoles
@testable import OpsDeckHealth
@testable import OpsDeckAssistant
@testable import OpsDeckUI

/// Answers with fixed text, an error, or nothing for a long time.
private struct StubRuntime: AssistantTextRuntime {
    var answer: @Sendable (AssistantPrompt, UInt64) async throws -> String

    func withModel<R: Sendable>(_ model: LocalMLXModel, _ body: @Sendable (@escaping AssistantWriter) async throws -> R) async throws -> R {
        try await body { prompt, seed in GeneratedText(text: try await answer(prompt, seed), tokenCount: 10, seconds: 0.5) }
    }
}

@Suite("Assistant and fleet banner", .serialized)
struct AssistantTests {
    private let nodes = [
        FleetNode(id: "s", displayName: "Mac Studio", chipName: "M2 Ultra", memoryTotalGB: 192, linkType: .thunderbolt, isLocal: true, reachability: .online,
                  telemetry: NodeTelemetrySnapshot(cpuPercent: 8, ramUsedGB: 92, ramTotalGB: 192)),
        FleetNode(id: "p", displayName: "MacBook Pro", chipName: "M3 Max", memoryTotalGB: 64, linkType: .thunderbolt, isLocal: false, reachability: .online,
                  telemetry: NodeTelemetrySnapshot(cpuPercent: 19, ramUsedGB: 29, ramTotalGB: 64, swapUsedGB: 0.2)),
        FleetNode(id: "a", displayName: "MacBook Air", chipName: "M2", memoryTotalGB: 16, linkType: .wifi, isLocal: false, reachability: .unavailable)
    ]
    private let plan = RolePlanSnapshot(
        roles: [FleetRole(id: "lib", name: "Library host", roleClass: .service), FleetRole(id: "app", name: "App host", roleClass: .service)],
        assignments: ["lib": ["a"], "app": ["a"]]
    )
    private let stubModel = LocalMLXModel(name: "stub", directory: URL(fileURLWithPath: "/nonexistent"), weightBytes: 1)

    /// The app binary that was built beside the test bundle.
    private static let appBinary: URL? = CommandLine.arguments
        .first { $0.contains(".xctest") }?
        .components(separatedBy: ".xctest").first
        .map { URL(fileURLWithPath: $0).deletingLastPathComponent().appendingPathComponent("OpsDeckApp") }
    private static var hasAppBinary: Bool { FileManager.default.isExecutableFile(atPath: appBinary?.path ?? "") }

    private var rules: AssistantAdvisoryReport {
        OpsDeckAssistantEngine().generateAdvisory(nodes: nodes, rolePlan: plan, alerts: [])
    }

    @Test("Fleet banner reports watch, warning, unavailable, critical and healthy states")
    func testFleetBanner() {
        func banner(_ nodes: [FleetNode], acknowledged: Set<String> = []) -> FleetBanner {
            let alerts = HealthEvaluator.evaluateFleetAlerts(nodes: nodes, rolePlan: plan, acknowledgedIDs: acknowledged)
            return HealthEvaluator.overallFleetBanner(nodes: nodes, rolePlan: plan, alerts: alerts)
        }
        func mac(_ telemetry: NodeTelemetrySnapshot) -> FleetNode {
            FleetNode(id: "m", displayName: "Mac mini", chipName: "M2", memoryTotalGB: 16, isLocal: false, reachability: .online, telemetry: telemetry)
        }
        #expect(banner([nodes[0]]) == FleetBanner(label: "FLEET HEALTHY", level: .healthy))
        #expect(banner(nodes) == FleetBanner(label: "FLEET: 1 WATCH · 1 UNAVAILABLE", level: .attention))
        #expect(banner(nodes, acknowledged: ["swap:p", "offline:a"]).label == "FLEET: 1 WATCH · 1 UNAVAILABLE")
        #expect(banner([nodes[0], mac(NodeTelemetrySnapshot(ramUsedGB: 14.4, ramTotalGB: 16))]).label == "FLEET: 1 WARNING")
        #expect(banner([nodes[0], mac(NodeTelemetrySnapshot(ramUsedGB: 4, ramTotalGB: 16, swapUsedGB: 1.8))]) == FleetBanner(label: "FLEET: 1 CRITICAL", level: .critical))
        #expect(banner([nodes[2]]) == FleetBanner(label: "FLEET OFFLINE", level: .critical))
        for check in HealthCheck.all where check.id == "offline" || check.id == "swap" {
            #expect(check.alerts(in: HealthEvaluator.evaluateFleetAlerts(nodes: nodes, rolePlan: plan)).count == 1)
        }
    }

    @Test("Generated text that contradicts the fleet facts is rejected and the built-in wording stays")
    func testGroundingChecks() async throws {
        let hint = try #require(AdvisoryPrompts.hint(rules.hints[0], nodes: nodes, rolePlan: plan))
        #expect(hint.check("Move Library host from MacBook Air to Mac Studio, which is online with 100 GB of memory free.") == nil)
        #expect(hint.check("Move Library host to MacBook Air, which is online with 100 GB of memory free.") != nil)
        #expect(hint.check("Move Library host to Mac Studio, which is online with 128 GB of memory free.") != nil)
        #expect(hint.check("Move Library host to MacBook Pro, which is online with 100 GB of memory free.") != nil)
        #expect(hint.check("Move Print server to Mac Studio, which is online.") != nil)

        let summary = AdvisoryPrompts.summary(nodes: nodes, rolePlan: plan)
        #expect(summary.count == 3) // the fleet, the unavailable Mac and the Mac on watch
        #expect(summary[0].check("3 of 3 Macs are online, and Mac Studio is healthy.") != nil)
        #expect(summary[1].check("MacBook Air is unavailable, but it holds no roles.") != nil)
        #expect(summary[1].check("MacBook Air is unavailable, and its roles Library host and App host are held and can be planned onto Mac Studio.") == nil)
        #expect(summary[1].check("MacBook Air is unavailable, so its roles Library host and App host are waiting for a new Mac.") != nil)

        // Only the hints pass, so only the hints are labelled as model text.
        let mixed = try await OpsDeckAssistantEngine().writeWithModel(
            stubModel, report: rules, nodes: nodes, rolePlan: plan,
            runtime: StubRuntime { prompt, _ in
                let role = prompt.user.contains("App host") ? "App host" : "Library host"
                return prompt.user.hasPrefix("Role:") ? "Move \(role) to Mac Studio, which is online with 100 GB of memory free." : "All 9 Macs are fine."
            }
        )
        #expect(mixed.hints.allSatisfy { $0.source == .mlx })
        #expect(mixed.summarySource == .rules)
        #expect(mixed.healthSummary == rules.healthSummary)
        #expect(mixed.isMixed && !mixed.isAllMLX)
        #expect(mixed.hints.map(\.suggestedAction) == rules.hints.map(\.suggestedAction))

        await #expect(throws: AssistantGenerationError.self) {
            try await OpsDeckAssistantEngine().writeWithModel(
                stubModel, report: rules, nodes: nodes, rolePlan: plan, runtime: StubRuntime { _, _ in "Everything is great." }
            )
        }
    }

    @MainActor
    private func settle(_ coordinator: AdvisoryCoordinator, seconds: Double = 5) async {
        let end = Date().addingTimeInterval(seconds)
        while coordinator.status == .generating, Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
    }

    @Test("A missing, failing or stuck model leaves built-in text on screen, and the footer says so")
    @MainActor
    func testFallbacks() async {
        struct Broken: Error {}
        let model = stubModel

        let missing = AdvisoryCoordinator(findModel: { nil })
        missing.update(nodes: nodes, rolePlan: plan, alerts: [])
        #expect(missing.report?.healthSummary == rules.healthSummary) // ready before any model work
        await settle(missing)
        #expect(missing.status == .noModel)
        #expect(missing.footer.contains("no usable MLX model") && !missing.footer.contains("On-device MLX"))

        let failing = AdvisoryCoordinator(runtime: StubRuntime { _, _ in throw Broken() }, findModel: { model })
        failing.update(nodes: nodes, rolePlan: plan, alerts: [])
        await settle(failing)
        #expect(failing.report?.generation == nil)
        #expect(failing.footer.hasPrefix("Built-in rules (MLX generation failed)"))

        let stuck = AdvisoryCoordinator(
            runtime: StubRuntime { _, _ in try await Task.sleep(for: .seconds(600)); return "" },
            findModel: { model }, timeout: .milliseconds(200)
        )
        stuck.update(nodes: nodes, rolePlan: plan, alerts: [])
        await settle(stuck)
        #expect(stuck.status == .failed("Generation timed out."))
        #expect(stuck.report?.healthSummary == rules.healthSummary)
    }

    @Test("A damaged cached model fails in the worker and never ends the app", .enabled(if: hasAppBinary))
    func testDamagedModel() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("opsdeck-model-\(UUID().uuidString)")
        let snapshot = root.appendingPathComponent("models--mlx-community--Damaged-4bit/snapshots/1")
        try FileManager.default.createDirectory(at: snapshot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(LocalMLXModelLocator.find(roots: [root]) == nil) // no files yet
        let config = #"{"architectures":["Qwen2ForCausalLM"],"model_type":"qwen2","hidden_size":896,"num_hidden_layers":2,"intermediate_size":64,"num_attention_heads":14,"rms_norm_eps":1e-6,"vocab_size":100,"num_key_value_heads":2}"#
        try Data(config.utf8).write(to: snapshot.appendingPathComponent("config.json"))
        try Data("{}".utf8).write(to: snapshot.appendingPathComponent("tokenizer.json"))
        try Data(#"{"chat_template":""}"#.utf8).write(to: snapshot.appendingPathComponent("tokenizer_config.json"))
        try Data(repeating: 7, count: 4096).write(to: snapshot.appendingPathComponent("model.safetensors"))

        let model = try #require(LocalMLXModelLocator.find(roots: [root]))
        #expect(model.name == "Damaged-4bit")
        #expect(LocalMLXModelLocator.find(roots: [root], weightLimit: 100) == nil) // too large for this Mac
        await #expect(throws: (any Error).self) {
            try await OpsDeckAssistantEngine().writeWithModel(model, report: rules, nodes: nodes, rolePlan: plan, runtime: WorkerTextRuntime(executable: Self.appBinary))
        }
    }

    /// Everything the Assistant can show or tell the model for a fleet.
    private func allText(_ report: AssistantAdvisoryReport, nodes: [FleetNode], rolePlan: RolePlanSnapshot) -> String {
        let prompts = report.hints.compactMap { AdvisoryPrompts.hint($0, nodes: nodes, rolePlan: rolePlan) }
            + AdvisoryPrompts.summary(nodes: nodes, rolePlan: rolePlan)
        let asked = prompts.flatMap { [$0.prompt.system, $0.prompt.user] + $0.prompt.examples.flatMap { [$0.user, $0.answer] } }
        return (report.hints.map(\.sentence) + [report.healthSummary] + asked).joined(separator: "\n").lowercased()
    }

    @MainActor
    private func demoFleet(_ assistant: AdvisoryCoordinator) -> (vm: OpsDeckViewModel, state: URL) {
        let state = FileManager.default.temporaryDirectory.appendingPathComponent("opsdeck-demo-\(UUID().uuidString)")
        return (OpsDeckViewModel(useFixture: true, stateDirectory: state, assistant: assistant), state)
    }

    private func expectNoDemoMoves(_ report: AssistantAdvisoryReport) {
        #expect(report.hints.allSatisfy { $0.suggestedAction == nil })
        for hint in report.hints {
            #expect(!hint.sentence.contains("Library host") && !hint.sentence.contains("App host"))
        }
        #expect(report.healthSummary.contains("Library host") && report.healthSummary.contains("App host"))
        #expect(report.healthSummary.contains("also on an online Mac") && !report.healthSummary.contains("planned"))
    }

    @Test("The demo fleet proposes no move for Library host or App host in built-in text")
    @MainActor
    func testDemoFleetFallback() async {
        let coordinator = AdvisoryCoordinator(findModel: { nil })
        let (vm, state) = demoFleet(coordinator)
        defer { try? FileManager.default.removeItem(at: state) }
        await settle(coordinator)
        guard let report = vm.advisory else { Issue.record("no report"); return }
        #expect(vm.rolePlan.heldOnlyOffline(in: vm.nodes).isEmpty)
        #expect(report.generation == nil)
        expectNoDemoMoves(report)
        #expect(!allText(report, nodes: vm.nodes, rolePlan: vm.rolePlan).contains("waiting for"))
        print("DEMO FALLBACK hints: \(report.hints.map(\.sentence)) summary: \(report.healthSummary)")
        #expect(vm.fleetBanner.label == "FLEET: 1 WATCH · 1 UNAVAILABLE")
    }

    @Test("A role is offered for a move only when no online Mac has it, in both writers")
    func testCopiesAndHeldRoles() {
        let engine = OpsDeckAssistantEngine()
        // Library host has a copy on the MacBook Pro. App host is only on the unavailable Mac.
        let mixed = RolePlanSnapshot(roles: plan.roles, assignments: ["lib": ["p", "a"], "app": ["a"]])
        let report = engine.generateAdvisory(nodes: nodes, rolePlan: mixed, alerts: [])
        #expect(report.hints.map(\.suggestedAction) == [.moveHeld(roleID: "app", fromOfflineNodeID: "a", toOnlineNodeID: "s")])
        #expect(report.healthSummary.contains("its App host role is held and can be planned onto Mac Studio"))
        let facts = AdvisoryPrompts.summary(nodes: nodes, rolePlan: mixed)[1].prompt.user
        #expect(facts.contains("Roles held: App host") && !facts.contains("Library host"))

        // No fleet shape brings the old phrase back, in built-in text, prompt facts or examples.
        let holders: [[String]] = [[], ["a"], ["p"], ["p", "a"]]
        for lib in holders {
            for app in holders {
                for fleet in [nodes, [nodes[0], nodes[2]], [nodes[2]], [nodes[0]]] {
                    let plan = RolePlanSnapshot(roles: self.plan.roles, assignments: ["lib": lib, "app": app])
                    let report = engine.generateAdvisory(nodes: fleet, rolePlan: plan, alerts: [])
                    let text = allText(report, nodes: fleet, rolePlan: plan)
                    #expect(!text.contains("waiting for") && !text.contains("new mac"))
                }
            }
        }

        let copies = RolePlanSnapshot(roles: plan.roles, assignments: ["lib": ["s", "a"], "app": ["p", "a"]])
        let check = AdvisoryPrompts.summary(nodes: nodes, rolePlan: copies)[1].check
        #expect(check("MacBook Air is unavailable, but its roles Library host and App host are also on an online Mac.") == nil)
        #expect(check("MacBook Air is unavailable, and its roles Library host and App host are held and can be planned onto Mac Studio.") != nil)
    }

    @Test("The demo fleet has no held roles outside the Assistant")
    @MainActor
    func testDemoFleetHeldRolesOutsideAssistant() throws {
        let (vm, state) = demoFleet(AdvisoryCoordinator(isEnabled: false))
        defer { try? FileManager.default.removeItem(at: state) }
        let air = try #require(vm.nodes.first { !$0.isOnline })
        #expect(vm.rolePlan.roles(on: air.id).map(\.name) == ["Library host", "App host"])
        #expect(vm.heldRoles.count == 0) // status strip, role board and events
        #expect(vm.rolePlan.heldOnlyOffline(on: air.id, in: vm.nodes).isEmpty) // fleet card and Health tab
        #expect(vm.rolePlan.offlineRolesNote(on: air.id, in: vm.nodes) == "Also on an online Mac: Library host, App host.")

        let alert = try #require(vm.alerts.first { $0.nodeID == air.id })
        #expect(alert.title == "MacBook Air unreachable · no roles held")
        #expect(alert.severity == .watch)
        let text = (vm.alerts.flatMap { [$0.title, $0.detail] } + vm.events.map(\.message)).joined(separator: "\n").lowercased()
        for phrase in ["can be planned", "ready to plan", "elsewhere", "held roles ("] { #expect(!text.contains(phrase)) }
        #expect(vm.fleetBanner.label == "FLEET: 1 WATCH · 1 UNAVAILABLE")
    }

    @Test("A role only on an unavailable Mac is still held outside the Assistant")
    @MainActor
    func testTrulyHeldRoleOutsideAssistant() throws {
        let (vm, state) = demoFleet(AdvisoryCoordinator(isEnabled: false))
        defer { try? FileManager.default.removeItem(at: state) }
        let air = try #require(vm.nodes.first { !$0.isOnline })
        // Take App host off the online Mac. Library host stays shared.
        vm.rolePlan.assignments["role-apphost"] = [air.id]
        #expect(vm.heldRoles.map(\.role.name) == ["App host"])
        #expect(vm.heldRolesEvent == "1 held role ready to plan")
        #expect(vm.rolePlan.heldOnlyOffline(on: air.id, in: vm.nodes).map(\.name) == ["App host"])

        let alert = try #require(HealthEvaluator.evaluateFleetAlerts(nodes: vm.nodes, rolePlan: vm.rolePlan).first { $0.nodeID == air.id })
        #expect(alert.title == "MacBook Air unreachable · 1 role held")
        #expect(alert.severity == .warning)
        #expect(alert.detail.hasSuffix("Held role (App host) can be planned onto an online Mac. Also on an online Mac: Library host."))

        vm.rolePlan.assignments["role-library"] = [air.id]
        #expect(vm.heldRoles.count == 2)
        #expect(vm.heldRolesEvent == "2 held roles ready to plan")
        #expect(vm.rolePlan.offlineRolesNote(on: air.id, in: vm.nodes) == "Held roles (Library host, App host) can be planned onto an online Mac.")
    }

    @Test("A cached MLX model describes the demo fleet without proposing a move",
          .enabled(if: LocalMLXModelLocator.find() != nil && hasAppBinary, "No MLX model is cached on this Mac"))
    @MainActor
    func testDemoFleetGeneration() async throws {
        let coordinator = AdvisoryCoordinator(runtime: WorkerTextRuntime(executable: Self.appBinary))
        let (vm, state) = demoFleet(coordinator)
        defer { try? FileManager.default.removeItem(at: state) }
        await settle(coordinator, seconds: 90)
        let report = try #require(vm.advisory)
        print("DEMO MLX hints: \(report.hints.map(\.sentence)) summary: \(report.healthSummary)")
        #expect(report.isAllMLX, "status: \(coordinator.status)")
        expectNoDemoMoves(report)
        #expect(!allText(report, nodes: vm.nodes, rolePlan: vm.rolePlan).contains("waiting for"))
        #expect(coordinator.footer.hasPrefix("On-device MLX ("))
    }

    @Test("A cached MLX model writes the hints and summary on device",
          .enabled(if: LocalMLXModelLocator.find() != nil && hasAppBinary, "No MLX model is cached on this Mac"))
    @MainActor
    func testRealGeneration() async throws {
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("opsdeck-assistant-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: log) }
        let coordinator = AdvisoryCoordinator(runtime: WorkerTextRuntime(executable: Self.appBinary), logURL: log)
        coordinator.update(nodes: nodes, rolePlan: plan, alerts: [])
        await settle(coordinator, seconds: 90)

        let report = try #require(coordinator.report)
        let generation = try #require(report.generation, "status: \(coordinator.status)")
        print("MLX LOG \(try String(contentsOf: log, encoding: .utf8))")
        #expect(generation.tokenCount > 20)
        #expect(report.isAllMLX)
        #expect(report.hints[0].rationale != rules.hints[0].rationale)
        #expect(report.healthSummary != rules.healthSummary)
        #expect(report.hints.map(\.suggestedAction) == rules.hints.map(\.suggestedAction))
        #expect(coordinator.footer.hasPrefix("On-device MLX (\(generation.modelName))"))
    }
}
