// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ContextCanvasIntegration",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ContextCanvasIntegration", targets: ["ContextCanvasIntegration"])
    ],
    targets: [
        .target(
            name: "ContextCanvasIntegration",
            path: "ContextCanvas",
            exclude: [
                "App.swift",
                "BridgeController.swift",
                "CanvasView.swift",
                "FileWatcher.swift",
                "TerminalController.swift",
                "Resources",
            ],
            sources: ["IntegrationHeuristics.swift"]
        ),
        .testTarget(
            name: "ContextCanvasIntegrationTests",
            dependencies: ["ContextCanvasIntegration"],
            path: "Tests/ContextCanvasIntegrationTests"
        ),
    ]
)
