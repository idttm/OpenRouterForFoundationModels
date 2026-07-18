import Foundation

/// Living checklist: package capability → demo surface → docs.
/// Keep in sync with `Docs/FeatureMatrix.md` when APIs change.
enum FeatureMatrix {
  struct Row: Identifiable {
    let id: String
    let capability: String
    let packageAPI: String
    let demoSurface: String
    let doc: String
    let osRequirement: String
    var verified: Bool
  }

  /// Source of truth for the Matrix tab (mirrors Docs/FeatureMatrix.md).
  static let rows: [Row] = [
    Row(
      id: "auth-apikey",
      capability: "API key auth (dev)",
      packageAPI: "AuthMode.apiKey",
      demoSurface: "Settings → API Key",
      doc: "README Authentication",
      osRequirement: "iOS 27",
      verified: true
    ),
    Row(
      id: "auth-proxied",
      capability: "Proxied auth (prod pattern)",
      packageAPI: "AuthMode.proxied + baseURL",
      demoSurface: "Settings → Proxied",
      doc: "README Authentication",
      osRequirement: "iOS 27",
      verified: true
    ),
    Row(
      id: "catalog-refresh",
      capability: "Live model catalog",
      packageAPI: "OpenRouterModelCatalog.refresh",
      demoSurface: "Catalog → Refresh",
      doc: "Docs/CatalogAndFreeModels.md",
      osRequirement: "iOS 27",
      verified: true
    ),
    Row(
      id: "catalog-free",
      capability: "Free filters / use cases",
      packageAPI: "ModelUseCase, ModelFilter",
      demoSurface: "Catalog chips",
      doc: "Docs/CatalogAndFreeModels.md",
      osRequirement: "iOS 27",
      verified: true
    ),
    Row(
      id: "catalog-resolve",
      capability: "Resolve hand-typed id",
      packageAPI: "resolve / resolveIfPresent",
      demoSurface: "Catalog resolve field",
      doc: "Docs/CatalogAndFreeModels.md",
      osRequirement: "iOS 27",
      verified: true
    ),
    Row(
      id: "ui-config",
      capability: "UI configuration from catalog",
      packageAPI: "ModelUIConfiguration",
      demoSurface: "Catalog row badges / Chat settings",
      doc: "Docs/CatalogAndFreeModels.md",
      osRequirement: "iOS 27",
      verified: true
    ),
    Row(
      id: "chat-stream",
      capability: "Streaming chat",
      packageAPI: "LanguageModelSession.streamResponse",
      demoSurface: "Chat tab",
      doc: "Docs/DemoApp.md",
      osRequirement: "iOS 27",
      verified: true
    ),
    Row(
      id: "reasoning",
      capability: "Reasoning effort",
      packageAPI: "OpenRouterReasoning + ReasoningPolicy",
      demoSurface: "Chat Effort menu + Settings",
      doc: "README Reasoning effort",
      osRequirement: "iOS 27",
      verified: true
    ),
    Row(
      id: "client-tools",
      capability: "Client-side tools",
      packageAPI: "Tool + session tools:",
      demoSurface: "Labs → Client tools",
      doc: "Docs/DemoApp.md",
      osRequirement: "iOS 27",
      verified: true
    ),
    Row(
      id: "plugins",
      capability: "OpenRouter plugins",
      packageAPI: "OpenRouterPlugin (web, file-parser, …)",
      demoSurface: "Labs → Plugins & provider",
      doc: "Docs/Architecture.md",
      osRequirement: "iOS 27",
      verified: true
    ),
    Row(
      id: "provider",
      capability: "Provider preferences",
      packageAPI: "ProviderPreferences",
      demoSurface: "Labs → Plugins & provider",
      doc: "Docs/Architecture.md",
      osRequirement: "iOS 27",
      verified: true
    ),
    Row(
      id: "fallbacks",
      capability: "Model fallbacks",
      packageAPI: "fallbackModels:",
      demoSurface: "Labs → Plugins & provider",
      doc: "README",
      osRequirement: "iOS 27",
      verified: true
    ),
    Row(
      id: "guided",
      capability: "Guided / structured output",
      packageAPI: "@Generable + respond(generating:)",
      demoSurface: "Labs → Guided generation",
      doc: "Docs/DemoApp.md",
      osRequirement: "iOS 27",
      verified: true
    ),
    Row(
      id: "profiles",
      capability: "Dynamic Profiles",
      packageAPI: "LanguageModelSession.Profile + .model",
      demoSurface: "Labs → Dynamic Profiles",
      doc: "Docs/DynamicProfiles.md",
      osRequirement: "iOS 27",
      verified: true
    ),
    Row(
      id: "errors",
      capability: "Error mapping",
      packageAPI: "OpenRouterError / ErrorMapper",
      demoSurface: "All tabs surface errors",
      doc: "Docs/Architecture.md",
      osRequirement: "iOS 27",
      verified: true
    ),
    Row(
      id: "attribution",
      capability: "App attribution headers",
      packageAPI: "AppAttribution",
      demoSurface: "ModelFactory (automatic)",
      doc: "Docs/Architecture.md",
      osRequirement: "iOS 27",
      verified: true
    ),
  ]
}
