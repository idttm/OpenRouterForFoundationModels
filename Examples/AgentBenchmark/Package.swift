// swift-tools-version: 6.2
import PackageDescription

// A runnable agent benchmark for OpenRouterForFoundationModels. Its own
// package so the library's products stay unchanged; it depends on the
// checkout it lives in.
let package = Package(
  name: "AgentBenchmark",
  // The same OS 27 floor as the package it depends on.
  platforms: [
    .iOS("27.0"), .macOS("27.0"), .visionOS("27.0"), .watchOS("27.0"),
  ],
  dependencies: [
    .package(path: "../..")
  ],
  targets: [
    // Invented scenarios, synthetic tools, the step policy, the run loop
    // and the checks.
    .target(
      name: "AgentBenchmarkKit",
      dependencies: [
        .product(name: "OpenRouterForFoundationModels", package: "OpenRouterForFoundationModels")
      ]
    ),

    // `swift run AgentBenchmark --list`
    .executableTarget(
      name: "AgentBenchmark",
      dependencies: [
        "AgentBenchmarkKit",
        .product(name: "OpenRouterForFoundationModels", package: "OpenRouterForFoundationModels"),
      ]
    ),

    // Offline smoke tests through the package's scripted transport.
    .testTarget(
      name: "AgentBenchmarkKitTests",
      dependencies: [
        "AgentBenchmarkKit",
        .product(name: "OpenRouterForFoundationModels", package: "OpenRouterForFoundationModels"),
      ]
    ),
  ]
)
