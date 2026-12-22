import Foundation
import Observation
import OpsDeckCore
import OpsDeckRoles
import OpsDeckHealth

/// Keeps Assistant text current. Built-in text is always ready at once, and a cached model replaces it
/// in the background, so a slow, missing or broken model never blocks the app.
@Observable
@MainActor
public final class AdvisoryCoordinator {
    public enum Status: Equatable, Sendable {
        case idle
        case generating
        case noModel
        case failed(String)
    }

    public private(set) var report: AssistantAdvisoryReport?
    public private(set) var status: Status = .idle

    private struct Inputs: Sendable {
        let report: AssistantAdvisoryReport
        let nodes: [FleetNode]
        let rolePlan: RolePlanSnapshot
        let signature: String
    }

    private let engine = OpsDeckAssistantEngine()
    private let runtime: any AssistantTextRuntime
    private let findModel: @Sendable () -> LocalMLXModel?
    private let isEnabled: Bool
    private let timeout: Duration
    private let minimumInterval: Duration
    private let maximumAge: TimeInterval
    private let logURL: URL?

    private var latest: Inputs?
    private var writtenSignature: String?
    private var failedSignature: String?
    /// A model that cannot run is left alone until this time or a manual refresh.
    private var retryAfter = Date.distantPast
    private var lastFinish: ContinuousClock.Instant?
    private var lastFinishDate = Date.distantPast
    private var runTask: Task<Void, Never>?
    private var runID = 0
    /// True while model code is still executing, even after its run was given up on.
    private var isModelBusy = false

    public init(
        runtime: any AssistantTextRuntime = WorkerTextRuntime(),
        findModel: @escaping @Sendable () -> LocalMLXModel? = { LocalMLXModelLocator.find() },
        isEnabled: Bool = true,
        timeout: Duration = .seconds(90),
        minimumInterval: Duration = .seconds(20),
        maximumAge: TimeInterval = 600,
        logURL: URL? = nil
    ) {
        self.runtime = runtime
        self.findModel = findModel
        self.isEnabled = isEnabled
        self.timeout = timeout
        self.minimumInterval = minimumInterval
        self.maximumAge = maximumAge
        self.logURL = logURL
    }

    /// Call after any fleet change. The model runs again only when the situation has changed, its text
    /// has aged out, or the user asked for a refresh.
    public func update(nodes: [FleetNode], rolePlan: RolePlanSnapshot, alerts: [FleetAlert], refresh: Bool = false) {
        let rules = engine.generateAdvisory(nodes: nodes, rolePlan: rolePlan, alerts: alerts)
        let signature = Self.signature(rules, nodes: nodes, rolePlan: rolePlan)
        latest = Inputs(report: rules, nodes: nodes, rolePlan: rolePlan, signature: signature)
        if refresh {
            failedSignature = nil
            retryAfter = .distantPast
        }

        let expired = Date().timeIntervalSince(lastFinishDate) > maximumAge
        if writtenSignature == signature {
            if !refresh && !expired { return }
        } else {
            report = rules
            writtenSignature = nil
            if failedSignature == signature && !expired { return }
        }
        start(immediately: refresh)
    }

    public func stop() {
        runID += 1
        runTask?.cancel()
        runTask = nil
        if status == .generating { status = .idle }
    }

    private func start(immediately: Bool) {
        guard isEnabled, runTask == nil, !isModelBusy, Date() >= retryAfter else { return }
        runID += 1
        let id = runID
        status = .generating
        var delay = Duration.milliseconds(300)
        if !immediately, let lastFinish { delay = max(delay, minimumInterval - lastFinish.duration(to: .now)) }
        runTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, self.runID == id, let inputs = self.latest else { return }
            await self.run(inputs, id: id)
        }
    }

    private func run(_ inputs: Inputs, id: Int) async {
        let engine = self.engine, runtime = self.runtime, findModel = self.findModel
        isModelBusy = true
        let started = ContinuousClock.now
        let work = Task.detached(priority: .utility) { () async throws -> AssistantAdvisoryReport? in
            guard let model = findModel() else { return nil }
            return try await engine.writeWithModel(
                model, report: inputs.report, nodes: inputs.nodes, rolePlan: inputs.rolePlan, runtime: runtime
            )
        }
        let monitor = logURL == nil ? nil : MainThreadMonitor()
        let watchdog = Task { [weak self, timeout] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            work.cancel()
            guard let self, id == self.runID else { return }
            self.retryAfter = Date().addingTimeInterval(self.maximumAge)
            self.log(event: "failed", detail: "Generation timed out.")
            self.finish(id: id, inputs: inputs, status: .failed("Generation timed out."), written: nil)
        }
        let result = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
        watchdog.cancel()
        isModelBusy = false
        let longestStall = monitor?.stop()
        let elapsed = started.duration(to: .now)

        switch result {
        case .success(let written?):
            log(written, elapsed: elapsed, longestStall: longestStall)
            finish(id: id, inputs: inputs, status: .idle, written: written)
        case .success(nil):
            log(event: "no-model", detail: "")
            finish(id: id, inputs: inputs, status: .noModel, written: nil)
        case .failure(let error):
            log(event: "failed", detail: error.localizedDescription)
            if case AssistantGenerationError.ungroundedText = error {} else if id == runID {
                retryAfter = Date().addingTimeInterval(maximumAge)
            }
            finish(id: id, inputs: inputs, status: .failed(error.localizedDescription), written: nil)
        }
    }

    private func finish(id: Int, inputs: Inputs, status: Status, written: AssistantAdvisoryReport?) {
        guard id == runID else { return }
        runID += 1
        runTask = nil
        self.status = status
        lastFinish = .now
        lastFinishDate = Date()
        guard let latest else { return }
        if latest.signature == inputs.signature {
            report = written ?? latest.report
            writtenSignature = written == nil ? nil : inputs.signature
            failedSignature = written == nil ? inputs.signature : nil
        } else {
            start(immediately: false) // the fleet changed while the model was writing
        }
    }

    /// Covers what the advice depends on, but not readings that drift from one sample to the next.
    private static func signature(_ report: AssistantAdvisoryReport, nodes: [FleetNode], rolePlan: RolePlanSnapshot) -> String {
        let macs = nodes.map { "\($0.id)|\($0.effectiveName)|\(HealthEvaluator.evaluateNode($0, rolePlan: rolePlan).level.rawValue)" }
        let roles = rolePlan.roles.map { "\($0.id)|\($0.name)|\((rolePlan.assignments[$0.id] ?? []).sorted().joined(separator: ","))" }
        return (macs + roles + report.hints.map(\.id)).joined(separator: "\n")
    }

    // MARK: Footer

    /// Names whatever wrote the text that is on screen.
    public var footer: String { sourceLabel(detailed: true) + " · suggests only, never acts" }
    public var shortFooter: String { sourceLabel(detailed: false) + " · suggests only, never acts" }

    private func sourceLabel(detailed: Bool) -> String {
        if let report, let generation = report.generation {
            let model = detailed ? "On-device MLX (\(generation.modelName))" : "On-device MLX"
            return report.isMixed ? "\(model) + built-in rules" : model
        }
        switch status {
        case .generating: return "Built-in rules, MLX is writing"
        case .noModel: return detailed ? "Built-in rules (no usable MLX model on this Mac)" : "Built-in rules, no MLX model"
        case .failed: return detailed ? "Built-in rules (MLX generation failed)" : "Built-in rules, MLX failed"
        case .idle: return "Built-in rules"
        }
    }

    // MARK: Optional diagnostics log

    private func log(_ report: AssistantAdvisoryReport, elapsed: Duration, longestStall: Double?) {
        guard logURL != nil, let generation = report.generation else { return }
        append([
            "event": "generated",
            "model": generation.modelName,
            "tokens": generation.tokenCount,
            "generation_seconds": generation.seconds,
            "elapsed_seconds": elapsed / .seconds(1),
            "longest_main_thread_gap_ms": longestStall ?? -1,
            "hints": report.hints.map { ["headline": $0.headline, "text": $0.rationale, "source": $0.source.rawValue] },
            "summary": report.healthSummary,
            "summary_source": report.summarySource.rawValue
        ])
    }

    private func log(event: String, detail: String) {
        guard logURL != nil else { return }
        append(["event": event, "detail": detail])
    }

    private func append(_ record: [String: Any]) {
        guard let logURL else { return }
        var record = record
        record["at"] = ISO8601DateFormatter().string(from: Date())
        guard var data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
        data.append(0x0A)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: logURL)
        }
    }
}

/// Measures the longest time the main thread went without running a 20 ms heartbeat.
@MainActor
private final class MainThreadMonitor {
    private var longestGap = 0.0
    private var last = ContinuousClock.now
    private var task: Task<Void, Never>?

    init() {
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(20))
                guard let self else { return }
                self.beat()
            }
        }
    }

    private func beat() {
        let now = ContinuousClock.now
        longestGap = max(longestGap, last.duration(to: now) / .milliseconds(1))
        last = now
    }

    func stop() -> Double {
        beat()
        task?.cancel()
        return longestGap
    }
}
