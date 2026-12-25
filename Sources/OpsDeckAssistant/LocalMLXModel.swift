import Foundation

/// A complete MLX text model already on this Mac. OpsDeck never downloads one.
public struct LocalMLXModel: Equatable, Sendable {
    public let name: String
    public let directory: URL
    public let weightBytes: Int64
}

public enum LocalMLXModelLocator {
    public static var defaultRoots: [URL] {
        let env = ProcessInfo.processInfo.environment
        var roots: [URL] = []
        if let hub = env["HF_HUB_CACHE"], !hub.isEmpty { roots.append(URL(fileURLWithPath: hub, isDirectory: true)) }
        if let home = env["HF_HOME"], !home.isEmpty {
            roots.append(URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("hub"))
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        roots.append(home.appendingPathComponent(".cache/huggingface/hub"))
        roots.append(home.appendingPathComponent("Library/Caches/models"))
        return roots
    }

    /// Weights above a tenth of physical memory are skipped so advice never pushes a Mac into swap.
    public static var defaultWeightLimit: Int64 {
        Int64(ProcessInfo.processInfo.physicalMemory / 10)
    }

    /// The largest usable cached model within the weight limit.
    public static func find(roots: [URL] = defaultRoots, weightLimit: Int64 = defaultWeightLimit) -> LocalMLXModel? {
        let fm = FileManager.default
        var found: [LocalMLXModel] = []
        for root in roots {
            let items = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            for item in items where item.lastPathComponent.lowercased().contains("mlx") {
                let snapshots = (try? fm.contentsOfDirectory(
                    at: item.appendingPathComponent("snapshots"), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
                )) ?? []
                let name = item.lastPathComponent.components(separatedBy: "--").last ?? item.lastPathComponent
                for directory in snapshots.isEmpty ? [item] : snapshots {
                    if let model = inspect(directory: directory, name: name), model.weightBytes <= weightLimit {
                        found.append(model)
                    }
                }
            }
        }
        return found.max { $0.weightBytes < $1.weightBytes }
    }

    /// Requires config, tokenizer and weights for an instruction-tuned causal language model.
    static func inspect(directory: URL, name: String) -> LocalMLXModel? {
        let fm = FileManager.default
        guard let configData = try? Data(contentsOf: directory.appendingPathComponent("config.json")),
              let config = try? JSONSerialization.jsonObject(with: configData) as? [String: Any],
              let architectures = config["architectures"] as? [String],
              architectures.contains(where: { $0.hasSuffix("ForCausalLM") }),
              fm.fileExists(atPath: directory.appendingPathComponent("tokenizer.json").path),
              let tokenizer = try? String(contentsOf: directory.appendingPathComponent("tokenizer_config.json"), encoding: .utf8),
              tokenizer.contains("chat_template")
                || fm.fileExists(atPath: directory.appendingPathComponent("chat_template.jinja").path)
        else { return nil }

        let files = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let bytes = files.filter { $0.pathExtension == "safetensors" }.reduce(Int64(0)) { total, file in
            let size = (try? fm.attributesOfItem(atPath: file.resolvingSymlinksInPath().path)[.size] as? NSNumber)?.int64Value
            return total + (size ?? 0)
        }
        guard bytes > 0 else { return nil }
        return LocalMLXModel(name: name, directory: directory, weightBytes: bytes)
    }
}
