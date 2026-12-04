import Foundation

/// Response from `GET /api/v1/models`.
package struct ModelsListResponse: Sendable, Decodable {
  package var data: [OpenRouterModelDescriptor]
}

/// One entry of OpenRouter's model list (`GET {baseURL}/models`), as
/// ``OpenRouterClient/listModels(headers:)`` returns it.
///
/// The fields this package reads are typed; ``raw`` is the whole entry as
/// received, for fields it does not model.
public struct OpenRouterModelDescriptor: Sendable, Hashable, Decodable {
  public var id: String
  public var name: String?
  public var created: Int?
  public var description: String?
  public var contextLength: Int?
  public var architecture: Architecture?
  public var pricing: Pricing?
  public var topProvider: TopProvider?
  public var supportedParameters: [String]?
  public var reasoning: ReasoningInfo?
  /// The entry as received; `nil` for a descriptor built in code.
  public var raw: JSONValue?

  /// `top_provider.max_completion_tokens`: the most tokens one answer may
  /// have, when OpenRouter says.
  public var maxCompletionTokens: Int? { topProvider?.maxCompletionTokens }
  /// `architecture.input_modalities` (`"text"`, `"image"`, `"file"`, …).
  public var inputModalities: [String]? { architecture?.inputModalities }
  /// `architecture.output_modalities`.
  public var outputModalities: [String]? { architecture?.outputModalities }

  public init(
    id: String,
    name: String? = nil,
    created: Int? = nil,
    description: String? = nil,
    contextLength: Int? = nil,
    architecture: Architecture? = nil,
    pricing: Pricing? = nil,
    topProvider: TopProvider? = nil,
    supportedParameters: [String]? = nil,
    reasoning: ReasoningInfo? = nil,
    raw: JSONValue? = nil
  ) {
    self.raw = raw
    self.id = id
    self.name = name
    self.created = created
    self.description = description
    self.contextLength = contextLength
    self.architecture = architecture
    self.pricing = pricing
    self.topProvider = topProvider
    self.supportedParameters = supportedParameters
    self.reasoning = reasoning
  }

  private enum CodingKeys: String, CodingKey {
    case id, name, created, description, architecture, pricing, reasoning
    case contextLength = "context_length"
    case topProvider = "top_provider"
    case supportedParameters = "supported_parameters"
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    name = try c.decodeIfPresent(String.self, forKey: .name)
    created = try c.decodeIfPresent(Int.self, forKey: .created)
    description = try c.decodeIfPresent(String.self, forKey: .description)
    contextLength = try c.decodeIfPresent(Int.self, forKey: .contextLength)
    architecture = try c.decodeIfPresent(Architecture.self, forKey: .architecture)
    pricing = try c.decodeIfPresent(Pricing.self, forKey: .pricing)
    topProvider = try c.decodeIfPresent(TopProvider.self, forKey: .topProvider)
    supportedParameters = try c.decodeIfPresent([String].self, forKey: .supportedParameters)
    reasoning = try c.decodeIfPresent(ReasoningInfo.self, forKey: .reasoning)
    raw = try JSONValue(from: decoder)
  }

  public struct Architecture: Sendable, Hashable, Decodable {
    public var modality: String?
    public var inputModalities: [String]?
    public var outputModalities: [String]?
    public var tokenizer: String?

    public init(
      modality: String? = nil,
      inputModalities: [String]? = nil,
      outputModalities: [String]? = nil,
      tokenizer: String? = nil
    ) {
      self.modality = modality
      self.inputModalities = inputModalities
      self.outputModalities = outputModalities
      self.tokenizer = tokenizer
    }

    private enum CodingKeys: String, CodingKey {
      case modality, tokenizer
      case inputModalities = "input_modalities"
      case outputModalities = "output_modalities"
    }
  }

  public struct Pricing: Sendable, Hashable, Decodable {
    public var prompt: String?
    public var completion: String?
    public var request: String?
    public var image: String?
    public var webSearch: String?
    public var inputCacheRead: String?
    public var inputCacheWrite: String?

    public init(
      prompt: String? = nil,
      completion: String? = nil,
      request: String? = nil,
      image: String? = nil,
      webSearch: String? = nil,
      inputCacheRead: String? = nil,
      inputCacheWrite: String? = nil
    ) {
      self.prompt = prompt
      self.completion = completion
      self.request = request
      self.image = image
      self.webSearch = webSearch
      self.inputCacheRead = inputCacheRead
      self.inputCacheWrite = inputCacheWrite
    }

    private enum CodingKeys: String, CodingKey {
      case prompt, completion, request, image
      case webSearch = "web_search"
      case inputCacheRead = "input_cache_read"
      case inputCacheWrite = "input_cache_write"
    }
  }

  public struct TopProvider: Sendable, Hashable, Decodable {
    public var contextLength: Int?
    public var maxCompletionTokens: Int?
    public var isModerated: Bool?

    public init(
      contextLength: Int? = nil,
      maxCompletionTokens: Int? = nil,
      isModerated: Bool? = nil
    ) {
      self.contextLength = contextLength
      self.maxCompletionTokens = maxCompletionTokens
      self.isModerated = isModerated
    }

    private enum CodingKeys: String, CodingKey {
      case contextLength = "context_length"
      case maxCompletionTokens = "max_completion_tokens"
      case isModerated = "is_moderated"
    }
  }

  public struct ReasoningInfo: Sendable, Hashable, Decodable {
    public var supportedEfforts: [String]?
    public var defaultEffort: String?
    public var defaultEnabled: Bool?
    public var mandatory: Bool?
    public var supportsMaxTokens: Bool?

    public init(
      supportedEfforts: [String]? = nil,
      defaultEffort: String? = nil,
      defaultEnabled: Bool? = nil,
      mandatory: Bool? = nil,
      supportsMaxTokens: Bool? = nil
    ) {
      self.supportedEfforts = supportedEfforts
      self.defaultEffort = defaultEffort
      self.defaultEnabled = defaultEnabled
      self.mandatory = mandatory
      self.supportsMaxTokens = supportsMaxTokens
    }

    private enum CodingKeys: String, CodingKey {
      case mandatory
      case supportedEfforts = "supported_efforts"
      case defaultEffort = "default_effort"
      case defaultEnabled = "default_enabled"
      case supportsMaxTokens = "supports_max_tokens"
    }
  }
}
