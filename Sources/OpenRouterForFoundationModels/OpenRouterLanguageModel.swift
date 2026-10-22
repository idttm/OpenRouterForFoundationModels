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
  /// Custom HTTP transport (scripted tests, host networking); `nil` uses `URLSession`.
  public let transport: OpenRouterTransportHandle?
  /// Retries, session id, prompt caching, structured output and image encoding.
  public let requestOptions: OpenRouterRequestOptions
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
  ///   - strictCapabilities: When true, a request that needs a capability the
  ///     model's declared capabilities lack (tools, images, structured output,
  ///     a fixed `reasoning:`) throws `LanguageModelError.unsupportedCapability`
  ///     instead of silently dropping it. Framework reasoning *hints* are always
  ///     dropped quietly. Id-only models allow everything (see ``OpenRouterModel``).
  ///   - baseURL: Override for proxies (use with ``AuthMode/proxied``).
  ///   - transport: Custom HTTP transport. `nil` (default) uses `URLSession`.
  ///     Pass a scripted transport to run sessions in tests without a network.
  ///   - requestOptions: Retries (on by default), `session_id`, prompt-cache
  ///     breakpoints, structured-output naming / `strict`, image encoding.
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
    timeout: TimeInterval = 120,
    transport: (any OpenRouterHTTPTransport)? = nil,
    requestOptions: OpenRouterRequestOptions = .default
  ) {
    self.transport = transport.map(OpenRouterTransportHandle.init)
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
    self.requestOptions = requestOptions
  }

  /// Convenience: raw model id string.
  ///
  /// An id-only model gets ``OpenRouterModel/Capabilities/permissiveUnknown``:
  /// tools, reasoning, structured output and images are sent and OpenRouter
  /// decides, so `strictCapabilities` never rejects the first call. For pickers
  /// and UI that must be honest about a model, resolve it with
  /// ``OpenRouterModelCatalog/resolve(id:refreshIfNeeded:)`` and pass the
  /// resolved ``OpenRouterModel`` (its capabilities are then authoritative).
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
    timeout: TimeInterval = 120,
    transport: (any OpenRouterHTTPTransport)? = nil,
    requestOptions: OpenRouterRequestOptions = .default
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
      timeout: timeout,
      transport: transport,
      requestOptions: requestOptions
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
    timeout: TimeInterval = 120,
    transport: (any OpenRouterHTTPTransport)? = nil,
    requestOptions: OpenRouterRequestOptions = .default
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
      timeout: timeout,
      transport: transport,
      requestOptions: requestOptions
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
      timeout: timeout,
      transport: transport,
      requestOptions: requestOptions
    )
  }
}
