import Foundation
import Metal
import MLX
import MLXLLM
import MLXLMCommon
import MLXHuggingFace
import HuggingFace
import Tokenizers

public struct AssistantPrompt: Sendable {
    public struct Example: Sendable {
        public let user: String
        public let answer: String

        public init(user: String, answer: String) {
            self.user = user
            self.answer = answer
        }
    }

    public let system: String
    public let examples: [Example]
    public let user: String

    public init(system: String, examples: [Example] = [], user: String) {
        self.system = system
        self.examples = examples
        self.user = user
    }
}

public struct GeneratedText: Equatable, Sendable {
    public let text: String
    public let tokenCount: Int
    public let seconds: Double

    public init(text: String, tokenCount: Int, seconds: Double) {
        self.text = text
        self.tokenCount = tokenCount
        self.seconds = seconds
    }
}

public enum AssistantGenerationError: LocalizedError, Equatable {
    case runtimeUnavailable(String)
    case ungroundedText(String)

    public var errorDescription: String? {
        switch self {
        case .runtimeUnavailable(let reason): return reason
        case .ungroundedText(let reason): return "The model's text did not match the fleet facts: \(reason)"
        }
    }
}

/// Writes one short answer. The seed lets a caller ask for a different attempt.
public typealias AssistantWriter = @Sendable (_ prompt: AssistantPrompt, _ seed: UInt64) async throws -> GeneratedText

/// Loads a cached model, lends it to one advisory run, then releases it.
public protocol AssistantTextRuntime: Sendable {
    func withModel<R: Sendable>(_ model: LocalMLXModel, _ body: @Sendable (@escaping AssistantWriter) async throws -> R) async throws -> R
}

public struct MLXTextRuntime: AssistantTextRuntime {
    private static let maxTokens = 90

    public init() {}

    public func withModel<R: Sendable>(
        _ model: LocalMLXModel,
        _ body: @Sendable (@escaping AssistantWriter) async throws -> R
    ) async throws -> R {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw AssistantGenerationError.runtimeUnavailable("No Metal device is available.")
        }
        Memory.cacheLimit = 32 * 1024 * 1024
        defer { Memory.clearCache() }
        // withError turns MLX runtime failures into thrown errors instead of ending the process.
        return try await withError {
            let container = try await Self.load(model)
            return try await body { prompt, seed in
                try await Self.write(prompt, seed: seed, container: container)
            }
        }
    }

    private static func load(_ model: LocalMLXModel) async throws -> ModelContainer {
        let tokenizerLoader = #huggingFaceTokenizerLoader()
        return try await LLMModelFactory.shared.loadContainer(from: model.directory, using: tokenizerLoader)
    }

    private static func write(_ prompt: AssistantPrompt, seed: UInt64, container: ModelContainer) async throws -> GeneratedText {
        try Task.checkCancellation()
        // The first attempt is greedy. Later attempts sample so they can differ.
        let parameters = GenerateParameters(maxTokens: maxTokens, temperature: seed == 0 ? 0 : 0.5, topP: 0.9, seed: seed)
        let stream: AsyncStream<Generation> = try await container.perform { context in
            let shots: [Chat.Message] = prompt.examples.flatMap { [.user($0.user), .assistant($0.answer)] }
            let input = try await context.processor.prepare(
                input: UserInput(chat: [.system(prompt.system)] + shots + [.user(prompt.user)])
            )
            return try generate(input: input, parameters: parameters, context: context)
        }
        var text = ""
        var tokens = 0
        var seconds = 0.0
        for await event in stream {
            switch event {
            case .chunk(let chunk): text += chunk
            case .info(let info):
                tokens = info.generationTokenCount
                seconds = info.promptTime + info.generateTime
            default: break
            }
        }
        try Task.checkCancellation()
        return GeneratedText(text: text.trimmingCharacters(in: .whitespacesAndNewlines), tokenCount: tokens, seconds: seconds)
    }
}
