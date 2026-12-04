import Foundation

/// Response from `GET /api/v1/models`.
///
/// Each row is read on its own: a row that is not an object or has no `id`
/// is skipped and every other row is kept, in order, so one malformed entry
/// never costs the host the whole list.
package struct ModelsListResponse: Sendable, Decodable {
  package var data: [OpenRouterModelDescriptor]

  package init(data: [OpenRouterModelDescriptor]) {
    self.data = data
  }

  private enum CodingKeys: String, CodingKey { case data }

  package init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    var rows = try c.nestedUnkeyedContainer(forKey: .data)
    var models: [OpenRouterModelDescriptor] = []
    while !rows.isAtEnd {
      if try rows.decodeNil() { continue }
      if let row = try rows.decode(Row.self).descriptor { models.append(row) }
    }
    data = models
  }

  /// One row; never throws, so the list moves on to the next.
  private struct Row: Decodable {
    let descriptor: OpenRouterModelDescriptor?
    init(from decoder: Decoder) {
      descriptor = try? OpenRouterModelDescriptor(from: decoder)
    }
  }
}

/// Lenient field reads for the model list: a field of an unexpected type is
/// `nil`, never a failure of its row (``OpenRouterModelDescriptor/raw`` keeps
/// it as received).
extension KeyedDecodingContainer {
  fileprivate func lenient<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
    (try? decodeIfPresent(type, forKey: key)) ?? nil
  }
}

/// One entry of OpenRouter's model list (`GET {baseURL}/models`), as
/// ``OpenRouterClient/listModels(headers:)`` returns it.
///
/// The fields this package reads are typed; ``raw`` is the whole entry as
/// received, for fields it does not model. Decoding needs only a non-empty
/// `id`: any other field of an unexpected type reads as `nil` (it is still in
/// ``raw``).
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
    guard !id.isEmpty else {
      throw DecodingError.dataCorruptedError(
        forKey: .id, in: c, debugDescription: "A model entry with an empty id.")
    }
    name = c.lenient(String.self, .name)
    created = c.lenient(Int.self, .created)
    description = c.lenient(String.self, .description)
    contextLength = c.lenient(Int.self, .contextLength)
    architecture = c.lenient(Architecture.self, .architecture)
    pricing = c.lenient(Pricing.self, .pricing)
    topProvider = c.lenient(TopProvider.self, .topProvider)
    supportedParameters = c.lenient([String].self, .supportedParameters)
    reasoning = c.lenient(ReasoningInfo.self, .reasoning)
    raw = try? JSONValue(from: decoder)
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

    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      modality = c.lenient(String.self, .modality)
      inputModalities = c.lenient([String].self, .inputModalities)
      outputModalities = c.lenient([String].self, .outputModalities)
      tokenizer = c.lenient(String.self, .tokenizer)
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

    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      prompt = c.lenient(String.self, .prompt)
      completion = c.lenient(String.self, .completion)
      request = c.lenient(String.self, .request)
      image = c.lenient(String.self, .image)
      webSearch = c.lenient(String.self, .webSearch)
      inputCacheRead = c.lenient(String.self, .inputCacheRead)
      inputCacheWrite = c.lenient(String.self, .inputCacheWrite)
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

    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      contextLength = c.lenient(Int.self, .contextLength)
      maxCompletionTokens = c.lenient(Int.self, .maxCompletionTokens)
      isModerated = c.lenient(Bool.self, .isModerated)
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

    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      supportedEfforts = c.lenient([String].self, .supportedEfforts)
      defaultEffort = c.lenient(String.self, .defaultEffort)
      defaultEnabled = c.lenient(Bool.self, .defaultEnabled)
      mandatory = c.lenient(Bool.self, .mandatory)
      supportsMaxTokens = c.lenient(Bool.self, .supportsMaxTokens)
    }
  }
}
