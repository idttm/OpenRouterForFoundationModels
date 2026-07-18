import Foundation
import FoundationModels
import OpenRouterAPI

/// OpenRouter as a Foundation Models server-side language model.
///
/// ```swift
/// let model = OpenRouterLanguageModel(
///   name: "anthropic/claude-sonnet-5",
///   auth: .apiKey(ProcessInfo.processInfo.environment["OPENROUTER_API_KEY"] ?? ""),
///   reasoning: .effort(.high)
/// )
/// let session = LanguageModelSession(model: model)
/// let response = try await session.respond(to: "Plan a trip to Kyoto.")
/// ```
public struct OpenRouterLanguageModel: Sendable {
  public let model: OpenRouterModel
  public let baseURL: URL
  public let timeout: TimeInterval
  public let fallbackModels: [String]
  public let provider: ProviderPreferences?
  public let fixedReasoning: OpenRouterReasoning?
  public let plugins: [OpenRouterPlugin]
  public let appAttribution: AppAttribution?
  public let strictCapabilities: Bool
  let authMode: AuthMode

  public static let defaultBaseURL = URL(string: "https://openrouter.ai/api/v1")!

  /// - Parameters:
  ///   - name: Model identity. Use a catalog entry, curated constant (``.auto``),
  ///     or any OpenRouter model id string.
  ///   - auth: `.apiKey` for development; `.proxied` for production relays.
  ///   - reasoning: Fixed reasoning effort/budget for every request (wins over
  ///     framework per-request hints).
  ///   - fallbackModels: Additional model ids tried when the primary fails.
  ///   - provider: Provider routing preferences (`sort`, `zdr`, `only`, …).
  ///   - plugins: OpenRouter server-side plugins (`web`, …).
  ///   - appAttribution: Optional `HTTP-Referer` / `X-OpenRouter-Title`.
  ///   - strictCapabilities: When true, unsupported guided generation / forced
  ///     reasoning throw instead of silently dropping.
  ///   - baseURL: Override for proxies (use with ``AuthMode/proxied``).
  public init(
    name: OpenRouterModel,
    auth: AuthMode,
    reasoning: OpenRouterReasoning? = nil,
    fallbackModels: [String] = [],
    provider: ProviderPreferences? = nil,
    plugins: [OpenRouterPlugin] = [],
    appAttribution: AppAttribution? = nil,
    strictCapabilities: Bool = true,
    baseURL: URL = OpenRouterLanguageModel.defaultBaseURL,
    timeout: TimeInterval = 120
  ) {
    self.model = name
    self.authMode = auth
    self.fixedReasoning = reasoning
    self.fallbackModels = fallbackModels
    self.provider = provider
    self.plugins = plugins
    self.appAttribution = appAttribution
    self.strictCapabilities = strictCapabilities
    self.baseURL = baseURL
    self.timeout = timeout
  }

  /// Convenience: raw model id string.
  ///
  /// Capabilities default to ``OpenRouterModel/Capabilities/unknown`` — fine
  /// for quick experiments, but for free models (or any hand-typed id) prefer
  /// ``OpenRouterModelCatalog/resolve(id:refreshIfNeeded:)`` then pass the
  /// resolved ``OpenRouterModel`` so tool/reasoning support is honest.
  public init(
    name: String,
    auth: AuthMode,
    reasoning: OpenRouterReasoning? = nil,
    fallbackModels: [String] = [],
    provider: ProviderPreferences? = nil,
    plugins: [OpenRouterPlugin] = [],
    appAttribution: AppAttribution? = nil,
    strictCapabilities: Bool = true,
    baseURL: URL = OpenRouterLanguageModel.defaultBaseURL,
    timeout: TimeInterval = 120
  ) {
    self.init(
      name: OpenRouterModel(id: name),
      auth: auth,
      reasoning: reasoning,
      fallbackModels: fallbackModels,
      provider: provider,
      plugins: plugins,
      appAttribution: appAttribution,
      strictCapabilities: strictCapabilities,
      baseURL: baseURL,
      timeout: timeout
    )
  }

  /// Build from a catalog-backed model, applying ``OpenRouterModel/suggestedReasoning``
  /// when `reasoning` is omitted.
  public init(
    catalogModel: OpenRouterModel,
    auth: AuthMode,
    reasoning: OpenRouterReasoning? = nil,
    applySuggestedReasoning: Bool = true,
    fallbackModels: [String] = [],
    provider: ProviderPreferences? = nil,
    plugins: [OpenRouterPlugin] = [],
    appAttribution: AppAttribution? = nil,
    strictCapabilities: Bool = true,
    baseURL: URL = OpenRouterLanguageModel.defaultBaseURL,
    timeout: TimeInterval = 120
  ) {
    let resolvedReasoning = reasoning ?? (applySuggestedReasoning ? catalogModel.suggestedReasoning : nil)
    self.init(
      name: catalogModel,
      auth: auth,
      reasoning: resolvedReasoning,
      fallbackModels: fallbackModels,
      provider: provider,
      plugins: plugins,
      appAttribution: appAttribution,
      strictCapabilities: strictCapabilities,
      baseURL: baseURL,
      timeout: timeout
    )
  }

  /// Idempotent. Currently a no-op — reserved for future interactive auth.
  public func authenticateIfNeeded() async throws {}

  /// Dynamic UI config for the underlying model (effort picker, tool badges, …).
  public var uiConfiguration: ModelUIConfiguration { model.uiConfiguration }
}

extension OpenRouterLanguageModel: LanguageModel {
  public typealias Executor = OpenRouterExecutor

  public var capabilities: LanguageModelCapabilities {
    var caps: [LanguageModelCapabilities.Capability] = []
    if model.capabilities.toolCalling { caps.append(.toolCalling) }
    if model.capabilities.vision { caps.append(.vision) }
    if model.capabilities.reasoning { caps.append(.reasoning) }
    if model.capabilities.guidedGeneration { caps.append(.guidedGeneration) }
    return LanguageModelCapabilities(caps)
  }

  public var executorConfiguration: OpenRouterExecutor.Configuration {
    .init(
      model: model,
      baseURL: baseURL,
      authMode: authMode,
      fallbackModels: fallbackModels,
      provider: provider,
      fixedReasoning: fixedReasoning,
      plugins: plugins,
      appAttribution: appAttribution,
      strictCapabilities: strictCapabilities,
      timeout: timeout
    )
  }
}
