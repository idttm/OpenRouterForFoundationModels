// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "OpenRouterForFoundationModels",
  // Every OS where Foundation Models supports server-side language models.
  // Spelled as strings because the .v27 constants require tools-version 6.4.
  platforms: [
    .iOS("27.0"), .macOS("27.0"), .visionOS("27.0"), .watchOS("27.0"),
  ],
  products: [
    .library(
      name: "OpenRouterForFoundationModels",
      targets: ["OpenRouterForFoundationModels"]
    ),
    // The low-level Chat Completions client alone, without Foundation Models.
    .library(
      name: "OpenRouterAPI",
      targets: ["OpenRouterAPI"]
    ),
  ],
  targets: [
    // Low-level OpenRouter Chat Completions client. No FoundationModels dependency.
    .target(name: "OpenRouterAPI"),

    // FoundationModels ↔ OpenRouter bridge.
    .target(
      name: "OpenRouterForFoundationModels",
      dependencies: ["OpenRouterAPI"]
    ),

    // Runnable usage example (`swift run OpenRouterExample`).
    .executableTarget(
      name: "OpenRouterExample",
      dependencies: ["OpenRouterForFoundationModels"],
      path: "Examples/OpenRouterExample"
    ),

    .testTarget(
      name: "OpenRouterAPITests",
      dependencies: ["OpenRouterAPI"],
      resources: [
        .copy("Fixtures")
      ]
    ),
    .testTarget(
      name: "OpenRouterForFoundationModelsTests",
      dependencies: ["OpenRouterForFoundationModels"]
    ),
  ]
)
