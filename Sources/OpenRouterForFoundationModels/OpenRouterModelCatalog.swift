import Foundation
import OpenRouterAPI

/// Live catalog of OpenRouter models for in-app pickers and capability-aware
/// selection. Independent of ``LanguageModelSession`` — refresh once, build
/// many model values.
///
/// ### Free models + dynamic config
/// ```swift
/// let catalog = OpenRouterModelCatalog(auth: .apiKey(key))
/// try await catalog.refresh()
///
/// // 1) Show only free agent-capable models
/// let freeAgents = catalog.models(for: .freeAgent)
///
/// // 2) User picks one → drive UI from catalog truth
/// let chosen = freeAgents[i]
/// let ui = chosen.uiConfiguration
/// // ui.showReasoningControls, ui.effortOptions, ui.supportsTools, …
///
/// // 3) Hand-typed free id → resolve before use
/// let resolved = try await catalog.resolve(id: "google/gemma-4-26b-a4b-it:free")
/// let model = OpenRouterLanguageModel(
///   name: resolved,
///   auth: .apiKey(key),
///   reasoning: resolved.suggestedReasoning  // or user pick from ui.effortOptions
/// )
/// ```
public actor OpenRouterModelCatalog {
  public static let defaultBaseURL = URL(string: "https://openrouter.ai/api/v1")!
  public static let defaultCacheTTL: TimeInterval = 3600

  private let client: OpenRouterClient
  /// Extra per-request headers (e.g. proxy auth from ``AuthMode/proxied(headers:)``).
  private let requestHeaders: [String: String]
  private let cacheTTL: TimeInterval
  private var cached: [OpenRouterModel] = []
  private var byID: [String: OpenRouterModel] = [:]
  private var fetchedAt: Date?
  /// Single-flight refresh so concurrent callers share one network fetch.
  private var inFlightRefresh: Task<[OpenRouterModel], Error>?

  /// A catalog fetching `GET {baseURL}/models` over `URLSession`.
  ///
  /// - Parameter auth: An API key (OpenRouter's host only) or a relay's
  ///   headers.
  /// - Throws: `OpenRouterError.invalidEndpoint` when `auth` may not be sent
  ///   to `baseURL`.
  public init(
    auth: AuthMode,
    baseURL: URL = OpenRouterModelCatalog.defaultBaseURL,
    cacheTTL: TimeInterval = OpenRouterModelCatalog.defaultCacheTTL,
    appAttribution: AppAttribution? = nil
  ) throws {
    try self.init(
      auth: auth, baseURL: baseURL, cacheTTL: cacheTTL, appAttribution: appAttribution,
      optionalTransport: nil)
  }

  /// A catalog fetching `GET {baseURL}/models` over your own transport.
  ///
  /// - Parameters:
  ///   - auth: An API key (OpenRouter's host only) or a relay's headers.
  ///   - transport: Your own HTTP transport (a relay host's networking stack,
  ///     a scripted transport in tests). The endpoint rule and headers are
  ///     the same as over `URLSession`.
  /// - Throws: `OpenRouterError.invalidEndpoint` when `auth` may not be sent
  ///   to `baseURL`.
  public init(
    auth: AuthMode,
    baseURL: URL = OpenRouterModelCatalog.defaultBaseURL,
    cacheTTL: TimeInterval = OpenRouterModelCatalog.defaultCacheTTL,
    appAttribution: AppAttribution? = nil,
    transport: any OpenRouterHTTPTransport
  ) throws {
    try self.init(
      auth: auth, baseURL: baseURL, cacheTTL: cacheTTL, appAttribution: appAttribution,
      optionalTransport: transport)
  }

  private init(
    auth: AuthMode,
    baseURL: URL,
    cacheTTL: TimeInterval,
    appAttribution: AppAttribution?,
    optionalTransport transport: (any OpenRouterHTTPTransport)?
  ) throws {
    try EndpointPolicy.validateBaseURL(baseURL, for: auth)
    let apiAuth: AuthMode
    let headers: [String: String]
    switch auth {
    case .apiKey(let key) where !key.isEmpty:
      apiAuth = .apiKey(key)
      headers = [:]
    case .proxied(let proxyHeaders):
      apiAuth = .proxied(headers: [:])
      headers = EndpointPolicy.sanitizeProxyHeaders(proxyHeaders)
    case .apiKey:
      apiAuth = .proxied(headers: [:])
      headers = [:]
    }
    let configuration = OpenRouterClient.Configuration(
      auth: apiAuth,
      baseURL: baseURL,
      appAttribution: appAttribution
    )
    if let transport {
      self.client = OpenRouterClient(configuration: configuration, transport: transport)
    } else {
      let sessionConfig = URLSessionConfiguration.default
      sessionConfig.timeoutIntervalForRequest = 60
      let session = URLSession(configuration: sessionConfig)
      self.client = OpenRouterClient(
        configuration: configuration,
        transport: URLSessionTransport(session: session)
      )
    }
    self.requestHeaders = headers
    self.cacheTTL = cacheTTL
  }

  /// Test/injection initializer.
  init(
    client: OpenRouterClient,
    requestHeaders: [String: String] = [:],
    cacheTTL: TimeInterval = OpenRouterModelCatalog.defaultCacheTTL
  ) {
    self.client = client
    self.requestHeaders = requestHeaders
    self.cacheTTL = cacheTTL
  }

  /// Seed the cache without a network (tests / offline fixtures).
  package func seed(_ models: [OpenRouterModel]) {
    cached = models
    byID = Dictionary(models.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    fetchedAt = Date()
  }

  private static func indexByID(_ models: [OpenRouterModel]) -> [String: OpenRouterModel] {
    Dictionary(models.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
  }

  /// Fetch (or return cached) models. Pass `force: true` to bypass TTL.
  @discardableResult
  public func refresh(force: Bool = false) async throws -> [OpenRouterModel] {
    if !force, let fetchedAt, Date().timeIntervalSince(fetchedAt) < cacheTTL, !cached.isEmpty {
      return cached
    }
    if let inFlightRefresh {
      return try await inFlightRefresh.value
    }
    let client = self.client
    let headers = self.requestHeaders
    let task = Task<[OpenRouterModel], Error> {
      let descriptors = try await client.listModels(headers: headers)
      return descriptors.map(OpenRouterModel.init(descriptor:))
    }
    inFlightRefresh = task
    do {
      let models = try await task.value
      cached = models
      byID = Self.indexByID(models)
      fetchedAt = Date()
      inFlightRefresh = nil
      return cached
    } catch {
      inFlightRefresh = nil
      throw error
    }
  }

  public func models() -> [OpenRouterModel] { cached }

  public func freeModels() -> [OpenRouterModel] {
    models(matching: .free)
  }

  public func models(for useCase: ModelUseCase) -> [OpenRouterModel] {
    models(matching: useCase.filter)
  }

  public func model(id: String) -> OpenRouterModel? {
    byID[id] ?? cached.first { $0.id == id }
  }

  public func models(matching filter: ModelFilter) -> [OpenRouterModel] {
    cached.filter { filter.matches($0) }
  }

  /// Resolve a hand-typed model id against the catalog so capabilities are
  /// honest (tools, reasoning, free status). Refreshes once if the cache is
  /// empty or the id is missing.
  ///
  /// - Parameter refreshIfNeeded: When true (default), fetches the catalog if
  ///   the id is not cached. When false, only looks at the in-memory cache.
  public func resolve(
    id: String,
    refreshIfNeeded: Bool = true
  ) async throws -> OpenRouterModel {
    if let hit = model(id: id) { return hit }
    if refreshIfNeeded {
      _ = try await refresh(force: cached.isEmpty ? false : true)
      if let hit = model(id: id) { return hit }
    }
    if cached.isEmpty {
      throw ModelCatalogError.catalogEmpty
    }
    throw ModelCatalogError.unknownModel(id: id)
  }

  /// Soft resolve for **unknown ids only**. Transport / auth failures still throw.
  ///
  /// - Returns catalog entry when known
  /// - On ``ModelCatalogError/unknownModel`` or empty catalog after a successful fetch:
  ///   returns a non-catalog model with ``OpenRouterModel/Capabilities/unknown``
  /// - Rethrows network / HTTP errors so callers can surface them
  public func resolveIfPresent(
    id: String,
    refreshIfNeeded: Bool = true
  ) async throws -> OpenRouterModel {
    do {
      return try await resolve(id: id, refreshIfNeeded: refreshIfNeeded)
    } catch let error as ModelCatalogError {
      switch error {
      case .unknownModel, .catalogEmpty:
        return OpenRouterModel(
          id: id,
          capabilities: .unknown,
          isFree: OpenRouterModel.detectFree(id: id, pricing: nil)
        )
      }
    }
  }
}

// MARK: - Filter

/// Predicate for filtering catalog entries in pickers.
public struct ModelFilter: Sendable, Hashable {
  public var query: String?
  /// When true, only free models (`:free`, zero price, or free router).
  public var freeOnly: Bool?
  public var requiresTools: Bool?
  public var requiresGuidedGeneration: Bool?
  public var requiresVision: Bool?
  public var requiresFileInput: Bool?
  public var requiresReasoning: Bool?
  /// Model must support **all** of these features.
  public var requiresAllFeatures: Set<ModelFeature>?
  /// Model must support **at least one** of these features.
  public var requiresAnyFeature: Set<ModelFeature>?
  public var maxPromptPrice: Decimal?
  public var minContextLength: Int?

  public init(
    query: String? = nil,
    freeOnly: Bool? = nil,
    requiresTools: Bool? = nil,
    requiresGuidedGeneration: Bool? = nil,
    requiresVision: Bool? = nil,
    requiresFileInput: Bool? = nil,
    requiresReasoning: Bool? = nil,
    requiresAllFeatures: Set<ModelFeature>? = nil,
    requiresAnyFeature: Set<ModelFeature>? = nil,
    maxPromptPrice: Decimal? = nil,
    minContextLength: Int? = nil
  ) {
    self.query = query
    self.freeOnly = freeOnly
    self.requiresTools = requiresTools
    self.requiresGuidedGeneration = requiresGuidedGeneration
    self.requiresVision = requiresVision
    self.requiresFileInput = requiresFileInput
    self.requiresReasoning = requiresReasoning
    self.requiresAllFeatures = requiresAllFeatures
    self.requiresAnyFeature = requiresAnyFeature
    self.maxPromptPrice = maxPromptPrice
    self.minContextLength = minContextLength
  }

  /// All free models.
  public static let free = ModelFilter(freeOnly: true)

  /// Free models with tool calling.
  public static let freeWithTools = ModelFilter(freeOnly: true, requiresTools: true)

  /// Free models with reasoning.
  public static let freeWithReasoning = ModelFilter(freeOnly: true, requiresReasoning: true)

  /// Build a filter for a use-case preset.
  public static func `for`(_ useCase: ModelUseCase) -> ModelFilter {
    useCase.filter
  }

  public func matches(_ model: OpenRouterModel) -> Bool {
    if freeOnly == true, !model.isFree { return false }

    if let query, !query.isEmpty {
      let q = query.lowercased()
      let hay = (model.id + " " + model.name + " " + (model.description ?? "")).lowercased()
      if !hay.contains(q) { return false }
    }
    if requiresTools == true, !model.capabilities.toolCalling { return false }
    if requiresGuidedGeneration == true, !model.capabilities.guidedGeneration { return false }
    if requiresVision == true, !model.capabilities.vision { return false }
    if requiresFileInput == true, !model.capabilities.fileInput { return false }
    if requiresReasoning == true, !model.capabilities.reasoning { return false }

    if let all = requiresAllFeatures, !all.isSubset(of: model.features) {
      return false
    }
    if let any = requiresAnyFeature, !any.isEmpty, any.isDisjoint(with: model.features) {
      return false
    }
    if let max = maxPromptPrice {
      // Free models with nil pricing still pass freeOnly; for paid price cap
      // require a known prompt price.
      if let price = model.pricing?.prompt {
        if price > max { return false }
      } else if model.isFree != true {
        return false
      }
    }
    if let minCtx = minContextLength {
      guard let ctx = model.contextLength, ctx >= minCtx else { return false }
    }
    return true
  }
}
