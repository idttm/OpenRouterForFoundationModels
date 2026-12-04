import Foundation
import OpenRouterAPI

/// An OpenRouter model identity and what it accepts.
///
/// Prefer constructing from a live catalog entry (``OpenRouterModelCatalog``)
/// so capabilities, free status, and reasoning options are accurate.
///
/// A model built from an id alone (`OpenRouterModel(id:)`, a string literal, or
/// `OpenRouterLanguageModel(name: "vendor/model", …)`) gets
/// ``Capabilities/permissiveUnknown``: tools, reasoning, structured output and
/// images are sent and OpenRouter decides. Capabilities you pass explicitly, and
/// catalog-backed capabilities, are authoritative: with `strictCapabilities`
/// a request that needs a capability they lack throws before any network call.
/// Call ``OpenRouterModelCatalog/resolve(id:refreshIfNeeded:)`` when you need
/// honest metadata for pickers and UI.
public struct OpenRouterModel: Sendable, Hashable, Identifiable {
  public let id: String
  public let name: String
  public let contextLength: Int?
  public let pricing: Pricing?
  public let capabilities: Capabilities
  public let reasoning: ReasoningSupport?
  public let supportedParameters: Set<String>
  public let inputModalities: Set<String>
  public let description: String?
  /// True when pricing is zero or the id uses the `:free` / free-router form.
  public let isFree: Bool
  /// Whether this value was built from a catalog descriptor (capabilities are
  /// authoritative) versus a hand-written id (capabilities may be unknown).
  public let isCatalogBacked: Bool
  /// `top_provider.max_completion_tokens` from the catalog: the most tokens
  /// one answer may have. `nil` when unknown (an id-only model).
  public let maxCompletionTokens: Int?

  /// A model with no known answer limit (``maxCompletionTokens`` is `nil`).
  public init(
    id: String,
    name: String? = nil,
    contextLength: Int? = nil,
    pricing: Pricing? = nil,
    capabilities: Capabilities? = nil,
    reasoning: ReasoningSupport? = nil,
    supportedParameters: Set<String> = [],
    inputModalities: Set<String> = ["text"],
    description: String? = nil,
    isFree: Bool? = nil,
    isCatalogBacked: Bool = false
  ) {
    self.init(
      id: id,
      name: name,
      contextLength: contextLength,
      pricing: pricing,
      capabilities: capabilities,
      reasoning: reasoning,
      supportedParameters: supportedParameters,
      inputModalities: inputModalities,
      description: description,
      isFree: isFree,
      isCatalogBacked: isCatalogBacked,
      maxCompletionTokens: nil
    )
  }

  /// A model with its answer limit, ``maxCompletionTokens``.
  public init(
    id: String,
    name: String? = nil,
    contextLength: Int? = nil,
    pricing: Pricing? = nil,
    capabilities: Capabilities? = nil,
    reasoning: ReasoningSupport? = nil,
    supportedParameters: Set<String> = [],
    inputModalities: Set<String> = ["text"],
    description: String? = nil,
    isFree: Bool? = nil,
    isCatalogBacked: Bool = false,
    maxCompletionTokens: Int?
  ) {
    self.maxCompletionTokens = maxCompletionTokens
    self.id = id
    self.name = name ?? id
    self.contextLength = contextLength
    self.pricing = pricing
    // Id-only: let the server decide. Explicit capabilities are authoritative.
    self.capabilities = capabilities ?? .permissiveUnknown
    self.reasoning = reasoning
    self.supportedParameters = supportedParameters
    self.inputModalities = inputModalities
    self.description = description
    self.isCatalogBacked = isCatalogBacked
    self.isFree = isFree ?? Self.detectFree(id: id, pricing: pricing)
  }

  /// Build from a catalog descriptor (derived capabilities + free detection).
  package init(descriptor: ModelDescriptor) {
    let params = Set(descriptor.supportedParameters ?? [])
    let inputs = Set(descriptor.architecture?.inputModalities ?? [])
    let reasoningSupport = ReasoningSupport(info: descriptor.reasoning)
    let pricing = Pricing(descriptor: descriptor.pricing)

    self.id = descriptor.id
    self.name = descriptor.name ?? descriptor.id
    self.contextLength = descriptor.contextLength ?? descriptor.topProvider?.contextLength
    self.maxCompletionTokens = descriptor.topProvider?.maxCompletionTokens
    self.pricing = pricing
    self.supportedParameters = params
    self.inputModalities = inputs
    self.description = descriptor.description
    self.reasoning = reasoningSupport
    self.isCatalogBacked = true
    self.isFree = Self.detectFree(id: descriptor.id, pricing: pricing)
    self.capabilities = Capabilities(
      toolCalling: params.contains("tools"),
      guidedGeneration: params.contains("structured_outputs") || params.contains("response_format"),
      vision: inputs.contains("image"),
      video: inputs.contains("video"),
      audio: inputs.contains("audio"),
      fileInput: inputs.contains("file"),
      samplingParams: params.contains("temperature") || params.contains("top_p"),
      reasoning: reasoningSupport != nil || params.contains("reasoning")
        || params.contains("include_reasoning") || params.contains("reasoning_effort")
    )
  }

  // MARK: - Free detection

  /// OpenRouter free models: zero prompt+completion price, `:free` suffix,
  /// or the free router id.
  public static func detectFree(id: String, pricing: Pricing?) -> Bool {
    if id == "openrouter/free" { return true }
    if id.hasSuffix(":free") { return true }
    if let pricing, pricing.isZeroRated { return true }
    return false
  }

  // MARK: - Features & dynamic config

  /// Features derived from capabilities / modalities (for filters and UI).
  public var features: Set<ModelFeature> {
    var set: Set<ModelFeature> = []
    if capabilities.toolCalling { set.insert(.toolCalling) }
    if capabilities.guidedGeneration { set.insert(.guidedGeneration) }
    if capabilities.vision { set.insert(.vision) }
    if capabilities.video { set.insert(.video) }
    if capabilities.audio { set.insert(.audio) }
    if capabilities.fileInput { set.insert(.fileInput) }
    if capabilities.reasoning { set.insert(.reasoning) }
    if capabilities.samplingParams { set.insert(.sampling) }
    return set
  }

  public func supports(_ feature: ModelFeature) -> Bool {
    features.contains(feature)
  }

  /// Suggested reasoning config when the app has no explicit user choice.
  /// `nil` when the model does not advertise reasoning.
  public var suggestedReasoning: OpenRouterReasoning? {
    guard capabilities.reasoning else { return nil }
    if let effort = reasoning?.defaultEffort {
      return .effort(effort)
    }
    if reasoning?.defaultEnabled == true {
      return .enabled
    }
    if reasoning?.mandatory == true {
      return .effort(reasoning?.supportedEfforts.first ?? .medium)
    }
    return nil
  }

  /// Dynamic picker / settings snapshot for this model.
  public var uiConfiguration: ModelUIConfiguration {
    let available = features
    let all = Set(ModelFeature.allCases)
    let efforts = reasoning?.supportedEfforts ?? []
    // When reasoning is advertised but efforts list is empty, offer the full ladder.
    let effortOptions: [OpenRouterReasoning.Effort] =
      efforts.isEmpty && capabilities.reasoning
      ? OpenRouterReasoning.Effort.allCases.filter { $0 != .none }
      : efforts.filter { $0 != .none }

    return ModelUIConfiguration(
      modelID: id,
      displayName: name,
      isFree: isFree,
      contextLength: contextLength,
      available: available,
      unavailable: all.subtracting(available),
      showReasoningControls: capabilities.reasoning,
      reasoningMandatory: reasoning?.mandatory ?? false,
      effortOptions: effortOptions,
      defaultEffort: reasoning?.defaultEffort,
      supportsReasoningTokenBudget: reasoning?.supportsMaxTokens ?? false,
      supportsTools: capabilities.toolCalling,
      supportsVision: capabilities.vision,
      supportsVideo: capabilities.video,
      supportsAudio: capabilities.audio,
      supportsFileInput: capabilities.fileInput,
      supportsGuidedGeneration: capabilities.guidedGeneration,
      suggestedReasoning: suggestedReasoning
    )
  }

  // MARK: - Curated shortcuts

  /// OpenRouter auto router — picks a model for the prompt.
  ///
  /// Id-only, so capabilities are ``Capabilities/permissiveUnknown``: the
  /// router receives tools / schema / reasoning and picks a model for them.
  public static let auto = OpenRouterModel(
    id: "openrouter/auto",
    name: "OpenRouter Auto",
    isFree: false,
    isCatalogBacked: false
  )

  /// OpenRouter free router — routes across free models.
  ///
  /// Id-only, so capabilities are ``Capabilities/permissiveUnknown``. Many free
  /// models lack tools or vision; prefer listing concrete free models via
  /// ``OpenRouterModelCatalog/models(for:)-7n1y8`` (`.freeChat`, `.freeAgent`).
  public static let free = OpenRouterModel(
    id: "openrouter/free",
    name: "OpenRouter Free Router",
    isFree: true,
    isCatalogBacked: false
  )

  // MARK: - Nested types

  public struct Capabilities: Sendable, Hashable {
    public var toolCalling: Bool
    public var guidedGeneration: Bool
    public var vision: Bool
    public var video: Bool
    public var audio: Bool
    public var fileInput: Bool
    public var samplingParams: Bool
    public var reasoning: Bool

    public init(
      toolCalling: Bool = false,
      guidedGeneration: Bool = false,
      vision: Bool = false,
      video: Bool = false,
      audio: Bool = false,
      fileInput: Bool = false,
      samplingParams: Bool = false,
      reasoning: Bool = false
    ) {
      self.toolCalling = toolCalling
      self.guidedGeneration = guidedGeneration
      self.vision = vision
      self.video = video
      self.audio = audio
      self.fileInput = fileInput
      self.samplingParams = samplingParams
      self.reasoning = reasoning
    }

    /// Nothing advertised. Passed explicitly it is authoritative: with
    /// `strictCapabilities`, tools / reasoning / schemas / images throw.
    /// ``OpenRouterModelCatalog/resolveIfPresent(id:refreshIfNeeded:)`` returns
    /// it for ids the catalog does not know.
    public static let unknown = Capabilities()

    /// Optimistic defaults: what an id-only model gets. Tools, structured
    /// output, images, sampling and reasoning are sent; OpenRouter decides.
    public static let permissiveUnknown = Capabilities(
      toolCalling: true,
      guidedGeneration: true,
      vision: true,
      video: false,
      audio: false,
      fileInput: false,
      samplingParams: true,
      reasoning: true
    )
  }

  public struct Pricing: Sendable, Hashable {
    public var prompt: Decimal?
    public var completion: Decimal?

    public init(prompt: Decimal? = nil, completion: Decimal? = nil) {
      self.prompt = prompt
      self.completion = completion
    }

    /// Both prompt and completion are present and zero.
    public var isZeroRated: Bool {
      guard let prompt, let completion else { return false }
      return prompt == 0 && completion == 0
    }

    package init(descriptor: ModelDescriptor.Pricing?) {
      self.prompt = descriptor?.prompt.flatMap(Self.decimal)
      self.completion = descriptor?.completion.flatMap(Self.decimal)
    }

    private static func decimal(_ raw: String) -> Decimal? {
      Decimal(string: raw)
    }
  }

  public struct ReasoningSupport: Sendable, Hashable {
    public var supportedEfforts: [OpenRouterReasoning.Effort]
    public var defaultEffort: OpenRouterReasoning.Effort?
    public var defaultEnabled: Bool
    public var mandatory: Bool
    public var supportsMaxTokens: Bool

    public init(
      supportedEfforts: [OpenRouterReasoning.Effort] = [],
      defaultEffort: OpenRouterReasoning.Effort? = nil,
      defaultEnabled: Bool = false,
      mandatory: Bool = false,
      supportsMaxTokens: Bool = false
    ) {
      self.supportedEfforts = supportedEfforts
      self.defaultEffort = defaultEffort
      self.defaultEnabled = defaultEnabled
      self.mandatory = mandatory
      self.supportsMaxTokens = supportsMaxTokens
    }

    package init?(info: ModelDescriptor.ReasoningInfo?) {
      guard let info else { return nil }
      let efforts =
        (info.supportedEfforts ?? []).compactMap { OpenRouterReasoning.Effort(rawValue: $0) }
      // Presence of a reasoning object means the model participates even when
      // supported_efforts is empty (some free models only set default_enabled).
      self.supportedEfforts = efforts
      self.defaultEffort = info.defaultEffort.flatMap(OpenRouterReasoning.Effort.init(rawValue:))
      self.defaultEnabled = info.defaultEnabled ?? false
      self.mandatory = info.mandatory ?? false
      self.supportsMaxTokens = info.supportsMaxTokens ?? false
    }
  }
}

extension OpenRouterModel: ExpressibleByStringLiteral {
  public init(stringLiteral value: String) {
    self.init(id: value)
  }
}
