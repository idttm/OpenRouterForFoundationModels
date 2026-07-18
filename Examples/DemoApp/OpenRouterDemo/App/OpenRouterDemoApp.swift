import SwiftUI

/// OpenRouterDemo — full-matrix reference app for OpenRouterForFoundationModels.
///
/// **Requires iOS 27** (Foundation Models server-side `LanguageModel` providers).
/// See `Docs/DemoApp.md` and `Docs/FeatureMatrix.md` in the package repo.
@main
struct OpenRouterDemoApp: App {
  @State private var environment = DemoEnvironment()

  var body: some Scene {
    WindowGroup {
      RootTabView()
        .environment(environment)
        .task {
          await environment.bootstrap()
        }
    }
  }
}
