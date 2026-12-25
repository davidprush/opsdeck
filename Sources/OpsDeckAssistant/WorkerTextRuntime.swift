import Foundation

private struct WorkerRequest: Codable {
    struct Example: Codable {
        let user: String
        let answer: String
    }

    let system: String
    let examples: [Example]
    let user: String
    let seed: UInt64
}

private struct WorkerReply: Codable {
    var ready = false
    var text: String?
    var tokenCount = 0
    var seconds = 0.0
    var error: String?
}

/// Runs the model in a second copy of this executable. Tokenizer and weight libraries can end their
/// process on a damaged model, so this keeps that away from the app. It also lets a stuck model be
/// stopped, and returns all model memory when the text is done.
public struct WorkerTextRuntime: AssistantTextRuntime {
    public static let argument = "--assistant-worker"

    private let executable: URL?

    public init(executable: URL? = Bundle.main.executableURL) {
        self.executable = executable
    }

    public func withModel<R: Sendable>(
        _ model: LocalMLXModel,
        _ body: @Sendable (@escaping AssistantWriter) async throws -> R
    ) async throws -> R {
        guard let executable else { throw AssistantGenerationError.runtimeUnavailable("The Assistant worker is missing.") }
        let worker = try WorkerProcess(executable: executable, modelDirectory: model.directory)
        defer { worker.stop() }
        return try await withTaskCancellationHandler {
            _ = try await worker.nextReply()
            return try await body { prompt, seed in
                try worker.send(WorkerRequest(
                    system: prompt.system, examples: prompt.examples.map { .init(user: $0.user, answer: $0.answer) }, user: prompt.user, seed: seed
                ))
                let reply = try await worker.nextReply()
                return GeneratedText(text: reply.text ?? "", tokenCount: reply.tokenCount, seconds: reply.seconds)
            }
        } onCancel: {
            worker.stop()
        }
    }

    // MARK: Worker side

    /// Serves requests until the app closes the pipe, then exits. Never returns.
    public static func runWorker(modelDirectory: String) -> Never {
        Task.detached {
            let model = LocalMLXModel(name: "", directory: URL(fileURLWithPath: modelDirectory, isDirectory: true), weightBytes: 0)
            do {
                try await MLXTextRuntime().withModel(model) { write in
                    reply(WorkerReply(ready: true))
                    while let line = readLine() {
                        let request = try JSONDecoder().decode(WorkerRequest.self, from: Data(line.utf8))
                        let prompt = AssistantPrompt(
                            system: request.system, examples: request.examples.map { .init(user: $0.user, answer: $0.answer) }, user: request.user
                        )
                        let result = try await write(prompt, request.seed)
                        reply(WorkerReply(text: result.text, tokenCount: result.tokenCount, seconds: result.seconds))
                    }
                }
                exit(0)
            } catch {
                reply(WorkerReply(error: error.localizedDescription))
                exit(1)
            }
        }
        dispatchMain()
    }

    private static func reply(_ value: WorkerReply) {
        guard var data = try? JSONEncoder().encode(value) else { return }
        data.append(0x0A)
        try? FileHandle.standardOutput.write(contentsOf: data)
    }
}

/// Used by one task at a time, except for stop, which is safe from any thread.
private final class WorkerProcess: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var lines: AsyncLineSequence<FileHandle.AsyncBytes>.AsyncIterator

    init(executable: URL, modelDirectory: URL) throws {
        process.executableURL = executable
        process.arguments = [WorkerTextRuntime.argument, modelDirectory.path]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.qualityOfService = .utility
        lines = output.fileHandleForReading.bytes.lines.makeAsyncIterator()
        // Writing to a worker that has ended must fail with an error, not a signal.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
    }

    func send(_ request: WorkerRequest) throws {
        var data = try JSONEncoder().encode(request)
        data.append(0x0A)
        try input.fileHandleForWriting.write(contentsOf: data)
    }

    func nextReply() async throws -> WorkerReply {
        while let line = try await lines.next() {
            guard let reply = try? JSONDecoder().decode(WorkerReply.self, from: Data(line.utf8)) else { continue }
            if let error = reply.error { throw AssistantGenerationError.runtimeUnavailable(error) }
            return reply
        }
        try Task.checkCancellation()
        throw AssistantGenerationError.runtimeUnavailable("The model could not be loaded or stopped early.")
    }

    func stop() {
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
}
