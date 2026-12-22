// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OpsDeck",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "OpsDeckCore", targets: ["OpsDeckCore"]),
        .library(name: "OpsDeckLink", targets: ["OpsDeckLink"]),
        .library(name: "OpsDeckTelemetry", targets: ["OpsDeckTelemetry"]),
        .library(name: "OpsDeckRoles", targets: ["OpsDeckRoles"]),
        .library(name: "OpsDeckHealth", targets: ["OpsDeckHealth"]),
        .library(name: "OpsDeckAssistant", targets: ["OpsDeckAssistant"]),
        .library(name: "OpsDeckNode", targets: ["OpsDeckNode"]),
        .library(name: "OpsDeckUI", targets: ["OpsDeckUI"]),
        .executable(name: "OpsDeckApp", targets: ["OpsDeckApp"]),
        .executable(name: "opsdeckctl", targets: ["opsdeckctl"])
    ],
    dependencies: [
        .package(url: "https://github.com/ml-explore/mlx-swift", .upToNextMinor(from: "0.33.0")),
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", .upToNextMinor(from: "3.33.0")),
        .package(url: "https://github.com/huggingface/swift-huggingface", from: "0.9.0"),
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.3.0")
    ],
    targets: [
        .target(
            name: "OpsDeckCore",
            dependencies: []
        ),
        .target(
            name: "OpsDeckTelemetry",
            dependencies: ["OpsDeckCore"]
        ),
        .target(
            name: "OpsDeckRoles",
            dependencies: ["OpsDeckCore"]
        ),
        .target(
            name: "OpsDeckLink",
            dependencies: ["OpsDeckCore", "OpsDeckRoles"]
        ),
        .target(
            name: "OpsDeckHealth",
            dependencies: ["OpsDeckCore", "OpsDeckRoles", "OpsDeckTelemetry"]
        ),
        .target(
            name: "OpsDeckAssistant",
            dependencies: [
                "OpsDeckCore",
                "OpsDeckRoles",
                "OpsDeckHealth",
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "MLXHuggingFace", package: "mlx-swift-lm"),
                .product(name: "HuggingFace", package: "swift-huggingface"),
                .product(name: "Tokenizers", package: "swift-transformers")
            ]
        ),
        .target(
            name: "OpsDeckNode",
            dependencies: [
                "OpsDeckCore",
                "OpsDeckLink",
                "OpsDeckTelemetry",
                "OpsDeckRoles",
                "OpsDeckHealth"
            ]
        ),
        .target(
            name: "OpsDeckUI",
            dependencies: [
                "OpsDeckNode",
                "OpsDeckCore",
                "OpsDeckLink",
                "OpsDeckTelemetry",
                "OpsDeckRoles",
                "OpsDeckHealth",
                "OpsDeckAssistant"
            ]
        ),
        .executableTarget(
            name: "OpsDeckApp",
            dependencies: ["OpsDeckCore", "OpsDeckAssistant", "OpsDeckNode", "OpsDeckUI"]
        ),
        .executableTarget(
            name: "opsdeckctl",
            dependencies: ["OpsDeckCore", "OpsDeckNode"]
        ),
        .testTarget(
            name: "OpsDeckTests",
            dependencies: [
                "OpsDeckCore",
                "OpsDeckLink",
                "OpsDeckTelemetry",
                "OpsDeckRoles",
                "OpsDeckHealth",
                "OpsDeckAssistant",
                "OpsDeckNode",
                "OpsDeckUI"
            ]
        )
    ]
)
