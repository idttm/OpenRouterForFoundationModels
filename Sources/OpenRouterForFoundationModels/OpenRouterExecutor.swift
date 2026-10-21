import Foundation
import FoundationModels
import OpenRouterAPI

/// Executes generation requests against OpenRouter Chat Completions.
///
/// One executor is created per unique ``Configuration`` and reused. Heavy
/// resources (the HTTP client) live here, not on ``OpenRouterLanguageModel``.
public struct OpenRouterExecutor: LanguageModelExecutor {
  public typealias Model = OpenRouterLanguageModel

  public struct Configuration: Hashable, Sendable {
    public let model: OpenRouterModel
    public let baseURL: URL
    public let authMode: AuthMode
    public let fallbackModels: [String]
    public let provider: ProviderPreferences?
    public let fixedReasoning: OpenRouterReasoning?
    public let plugins: [OpenRouterPlugin]
    public let appAttribution: AppAttribution?
    public let strictCapabilities: Bool
    public let timeout: TimeInterval
    /// Custom HTTP transport; `nil` uses `URLSession`. Part of the executor's
    /// identity, so a model with its own transport gets its own executor.
    public let transport: OpenRouterTransportHandle?

    public init(
      model: OpenRouterModel,
      baseURL: URL,
      authMode: AuthMode,
      fallbackModels: [String] = [],
      provider: ProviderPreferences? = nil,
      fixedReasoning: OpenRouterReasoning? = nil,
      plugins: [OpenRouterPlugin] = [],
      appAttribution: AppAttribution? = nil,
      strictCapabilities: Bool = true,
      timeout: TimeInterval,
      transport: OpenRouterTransportHandle? = nil
    ) {
      self.model = model
      self.baseURL = baseURL
      self.authMode = authMode
      self.fallbackModels = fallbackModels
      self.provider = provider
      self.fixedReasoning = fixedReasoning
      self.plugins = plugins
      self.appAttribution = appAttribution
      self.strictCapabilities = strictCapabilities
      self.timeout = timeout
      self.transport = transport
    }
  }

  private let configuration: Configuration
  private let client: OpenRouterClient

  public init(configuration: Configuration) throws {
    try EndpointPolicy.validateBaseURL(configuration.baseURL, for: configuration.authMode)
    if let handle = configuration.transport {
      self.init(configuration: configuration, transport: HostTransportAdapter(base: handle.transport))
      return
    }
    let sessionConfig = URLSessionConfiguration.default
    sessionConfig.timeoutIntervalForRequest = configuration.timeout
    self.init(
      configuration: configuration,
      transport: URLSessionTransport(session: URLSession(configuration: sessionConfig))
    )
  }

  /// Injects the transport so the executor can be exercised without a network.
  init(configuration: Configuration, transport: any HTTPTransport) {
    self.configuration = configuration

    let auth: OpenRouterAPI.Configuration.Auth
    switch configuration.authMode {
    case .apiKey(let key) where !key.isEmpty:
      auth = .apiKey(key)
    case .apiKey, .proxied:
      // Empty key or proxied: client omits Authorization; proxy headers applied per-request.
      auth = .none
    }
    let apiConfig = OpenRouterAPI.Configuration(
      auth: auth,
      baseURL: configuration.baseURL,
      httpReferer: configuration.appAttribution?.referer,
      appTitle: configuration.appAttribution?.title
    )
    self.client = OpenRouterClient(configuration: apiConfig, transport: transport)
  }

  public func prewarm(model: OpenRouterLanguageModel, transcript: Transcript) {}

  public func respond(
    to request: LanguageModelExecutorGenerationRequest,
    model: OpenRouterLanguageModel,
    streamingInto channel: LanguageModelExecutorGenerationChannel
  ) async throws {
    do {
      // 1. Re-validate endpoint (config may have been built without the public init).
      try EndpointPolicy.validateBaseURL(configuration.baseURL, for: configuration.authMode)

      // 2. Map framework request → OpenRouter chat body (tools, schema, reasoning, …).
      let built = try RequestBuilder.build(
        from: request,
        model: configuration.model,
        fallbackModels: configuration.fallbackModels,
        provider: configuration.provider,
        fixedReasoning: configuration.fixedReasoning,
        plugins: configuration.plugins,
        strictCapabilities: configuration.strictCapabilities
      )

      // 3. Stream SSE and translate chunks into channel events. Earlier tool
      //    rounds of this turn recorded their cost on the transcript; the
      //    translator adds this step's cost to report the turn total.
      let translator = EventTranslator(
        priorTurnCost: OpenRouterUsageMetadata.priorTurnCost(in: request.transcript)
      )
      try await stream(built.request, with: translator, into: channel)
    } catch {
      // 4. Never surface package-internal APIError to callers.
      throw ErrorMapper.map(error)
    }
  }

  // MARK: - Private

  private func stream(
    _ request: ChatCompletionRequest,
    with translator: EventTranslator,
    into channel: LanguageModelExecutorGenerationChannel
  ) async throws {
    let headers = try await authHeaders()
    try await translator.translate(client.stream(request, headers: headers), into: channel)
  }

  private func authHeaders() async throws -> [String: String] {
    switch configuration.authMode {
    case .apiKey(let key):
      // Non-empty key is attached by OpenRouterClient; empty is a hard fail here.
      guard !key.isEmpty else { throw OpenRouterError.missingOrInvalidCredential }
      return [:]
    case .proxied:
      return configuration.authMode.sanitizedProxyHeaders
    }
  }
}
