import Foundation

/// A function tool for chat completions
/// (`{"type":"function","function":{"name","description","parameters","strict"}}`).
/// The host runs its calls: they arrive as
/// ``OpenRouterChatResponse/functionCalls`` and go back as `tool` messages.
public struct OpenRouterFunctionTool: Sendable, Hashable, Codable {
  /// Always `"function"`.
  public var type: String
  public var function: FunctionDescription

  /// A function tool. `strict` is `nil` by default: the key is not written
  /// and the provider applies its own default.
  public init(name: String, description: String?, parameters: JSONValue, strict: Bool? = nil) {
    self.type = "function"
    self.function = FunctionDescription(
      name: name,
      description: description,
      parameters: parameters,
      strict: strict
    )
  }

  public struct FunctionDescription: Sendable, Hashable, Codable {
    public var name: String
    public var description: String?
    /// The arguments' JSON Schema. Its `properties` are sent in the order an
    /// `x-order` array next to them lists (Foundation Models records one);
    /// the `x-order` hint itself is never sent.
    public var parameters: JSONValue
    /// `strict` as sent; `nil` writes no key.
    public var strict: Bool?

    public init(
      name: String, description: String?, parameters: JSONValue, strict: Bool? = nil
    ) {
      self.name = name
      self.description = description
      self.parameters = parameters
      self.strict = strict
    }

    private enum CodingKeys: String, CodingKey {
      case name, description, parameters, strict
    }

    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      name = try c.decode(String.self, forKey: .name)
      description = try c.decodeIfPresent(String.self, forKey: .description)
      parameters = try c.decode(JSONValue.self, forKey: .parameters)
      strict = try c.decodeIfPresent(Bool.self, forKey: .strict)
    }

    public func encode(to encoder: Encoder) throws {
      var c = encoder.container(keyedBy: CodingKeys.self)
      try c.encode(name, forKey: .name)
      try c.encodeIfPresent(description, forKey: .description)
      // Arguments are generated in schema order, so the order is kept on the wire.
      try c.encode(OrderedSchema(parameters), forKey: .parameters)
      try c.encodeIfPresent(strict, forKey: .strict)
    }
  }
}

/// One entry of a request's `tools`.
public enum OpenRouterTool: Sendable, Hashable, Codable {
  /// A function tool; the host runs its calls.
  case function(OpenRouterFunctionTool)
  /// OpenRouter's server-side web search
  /// (`{"type":"openrouter:web_search","parameters":{…}}`): OpenRouter runs
  /// the searches, the answer cites its sources as `url_citation`
  /// annotations (``OpenRouterChatResponse/citations``), and the usage counts
  /// them (``OpenRouterUsage/webSearchRequests``).
  case webSearch(OpenRouterWebSearchTool)
  /// Any other OpenRouter server tool: `{"type":<type>,"parameters":<parameters>}`
  /// (`parameters` omitted when `nil`).
  case server(type: String, parameters: JSONValue?)
  /// Any other entry, sent exactly as given (a JSON object with a `type`).
  case raw(JSONValue)

  /// The function tool of a ``function(_:)`` entry, else `nil`.
  public var functionTool: OpenRouterFunctionTool? {
    if case .function(let tool) = self { return tool }
    return nil
  }

  /// Decodes losslessly: an entry becomes a typed case only when that case
  /// encodes back to the same JSON; anything else (a field this package does
  /// not model, a malformed typed entry) is ``raw(_:)``.
  public init(from decoder: Decoder) throws {
    let entry = try JSONValue(from: decoder)
    let typed: OpenRouterTool?
    switch entry.objectString("type") {
    case "function"?:
      typed = (try? OpenRouterFunctionTool(from: decoder)).map { .function($0) }
    case OpenRouterWebSearchTool.type?:
      typed = (try? OpenRouterWebSearchTool(from: decoder)).map { .webSearch($0) }
    case let type? where Set(entry.objectKeys).isSubset(of: ["type", "parameters"]):
      typed = .server(type: type, parameters: entry.objectValue("parameters"))
    default:
      typed = nil
    }
    if let typed, JSONValue.encoded(typed) == entry {
      self = typed
    } else {
      self = .raw(entry)
    }
  }

  public func encode(to encoder: Encoder) throws {
    switch self {
    case .function(let tool):
      try tool.encode(to: encoder)
    case .webSearch(let tool):
      try tool.encode(to: encoder)
    case .server(let type, let parameters):
      var c = encoder.container(keyedBy: ServerKeys.self)
      try c.encode(type, forKey: .type)
      try c.encodeIfPresent(parameters, forKey: .parameters)
    case .raw(let value):
      try value.encode(to: encoder)
    }
  }

  private enum ServerKeys: String, CodingKey { case type, parameters }
}

/// OpenRouter's server-side web search tool. Every parameter is optional;
/// with none set the entry is `{"type":"openrouter:web_search"}`.
public struct OpenRouterWebSearchTool: Sendable, Hashable, Codable {
  /// `"openrouter:web_search"`.
  public static let type = "openrouter:web_search"

  /// An approximate location that localises results
  /// (`{"type":"approximate","city":…,"region":…,"country":…}`).
  public struct UserLocation: Sendable, Hashable, Codable {
    public var city: String?
    public var region: String?
    public var country: String?

    public init(city: String? = nil, region: String? = nil, country: String? = nil) {
      self.city = city
      self.region = region
      self.country = country
    }

    private enum CodingKeys: String, CodingKey { case type, city, region, country }

    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      city = try c.decodeIfPresent(String.self, forKey: .city)
      region = try c.decodeIfPresent(String.self, forKey: .region)
      country = try c.decodeIfPresent(String.self, forKey: .country)
    }

    public func encode(to encoder: Encoder) throws {
      var c = encoder.container(keyedBy: CodingKeys.self)
      try c.encode("approximate", forKey: .type)
      try c.encodeIfPresent(city, forKey: .city)
      try c.encodeIfPresent(region, forKey: .region)
      try c.encodeIfPresent(country, forKey: .country)
    }
  }

  /// `engine`: which search engine OpenRouter uses.
  public var engine: String?
  /// `mode`, as OpenRouter names it.
  public var mode: String?
  /// `max_uses`: the most searches the model may run.
  public var maxUses: Int?
  /// `max_total_results`: the most results across all searches.
  public var maxTotalResults: Int?
  /// `max_results`: the most results of one search.
  public var maxResults: Int?
  /// `max_characters`: the most characters of page content per result.
  public var maxCharacters: Int?
  /// `user_location`.
  public var userLocation: UserLocation?
  /// `allowed_domains`: search only these domains.
  public var allowedDomains: [String]?
  /// `excluded_domains`: never these domains.
  public var excludedDomains: [String]?

  public init(
    engine: String? = nil,
    mode: String? = nil,
    maxUses: Int? = nil,
    maxTotalResults: Int? = nil,
    maxResults: Int? = nil,
    maxCharacters: Int? = nil,
    userLocation: UserLocation? = nil,
    allowedDomains: [String]? = nil,
    excludedDomains: [String]? = nil
  ) {
    self.engine = engine
    self.mode = mode
    self.maxUses = maxUses
    self.maxTotalResults = maxTotalResults
    self.maxResults = maxResults
    self.maxCharacters = maxCharacters
    self.userLocation = userLocation
    self.allowedDomains = allowedDomains
    self.excludedDomains = excludedDomains
  }

  private enum EntryKeys: String, CodingKey { case type, parameters }

  private enum CodingKeys: String, CodingKey {
    case engine, mode
    case maxUses = "max_uses"
    case maxTotalResults = "max_total_results"
    case maxResults = "max_results"
    case maxCharacters = "max_characters"
    case userLocation = "user_location"
    case allowedDomains = "allowed_domains"
    case excludedDomains = "excluded_domains"
  }

  /// Decodes a whole tool entry (`type` and `parameters`).
  public init(from decoder: Decoder) throws {
    let entry = try decoder.container(keyedBy: EntryKeys.self)
    let type = try entry.decode(String.self, forKey: .type)
    guard type == Self.type else {
      throw DecodingError.dataCorruptedError(
        forKey: .type, in: entry, debugDescription: "Not an \(Self.type) tool")
    }
    self.init()
    guard entry.contains(.parameters) else { return }
    let c = try entry.nestedContainer(keyedBy: CodingKeys.self, forKey: .parameters)
    engine = try c.decodeIfPresent(String.self, forKey: .engine)
    mode = try c.decodeIfPresent(String.self, forKey: .mode)
    maxUses = try c.decodeIfPresent(Int.self, forKey: .maxUses)
    maxTotalResults = try c.decodeIfPresent(Int.self, forKey: .maxTotalResults)
    maxResults = try c.decodeIfPresent(Int.self, forKey: .maxResults)
    maxCharacters = try c.decodeIfPresent(Int.self, forKey: .maxCharacters)
    userLocation = try c.decodeIfPresent(UserLocation.self, forKey: .userLocation)
    allowedDomains = try c.decodeIfPresent([String].self, forKey: .allowedDomains)
    excludedDomains = try c.decodeIfPresent([String].self, forKey: .excludedDomains)
  }

  /// Encodes the whole tool entry; `parameters` is left out when no
  /// parameter is set.
  public func encode(to encoder: Encoder) throws {
    var entry = encoder.container(keyedBy: EntryKeys.self)
    try entry.encode(Self.type, forKey: .type)
    guard self != OpenRouterWebSearchTool() else { return }
    var c = entry.nestedContainer(keyedBy: CodingKeys.self, forKey: .parameters)
    try c.encodeIfPresent(engine, forKey: .engine)
    try c.encodeIfPresent(mode, forKey: .mode)
    try c.encodeIfPresent(maxUses, forKey: .maxUses)
    try c.encodeIfPresent(maxTotalResults, forKey: .maxTotalResults)
    try c.encodeIfPresent(maxResults, forKey: .maxResults)
    try c.encodeIfPresent(maxCharacters, forKey: .maxCharacters)
    try c.encodeIfPresent(userLocation, forKey: .userLocation)
    try c.encodeIfPresent(allowedDomains, forKey: .allowedDomains)
    try c.encodeIfPresent(excludedDomains, forKey: .excludedDomains)
  }
}

/// The request's `tool_choice`.
public enum OpenRouterToolChoice: Sendable, Hashable, Codable {
  /// `"none"`: the tools are described but the model may not call one (a
  /// hosted tool such as web search does not run). Named `disabled`, not
  /// `none`, so that `toolChoice: .disabled` can never be read as
  /// `Optional.none` (which sends no `tool_choice` at all).
  case disabled
  /// `"auto"`: the model decides.
  case auto
  /// `"required"`: the model must call a tool.
  case required
  case function(name: String)

  public init(from decoder: Decoder) throws {
    if let s = try? decoder.singleValueContainer().decode(String.self) {
      switch s {
      case "none": self = .disabled
      case "auto": self = .auto
      case "required": self = .required
      default:
        throw DecodingError.dataCorrupted(
          .init(codingPath: decoder.codingPath, debugDescription: "Unknown tool_choice '\(s)'")
        )
      }
      return
    }
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let type = try c.decode(String.self, forKey: .type)
    guard type == "function" else {
      throw DecodingError.dataCorruptedError(
        forKey: .type, in: c, debugDescription: "Expected function tool_choice"
      )
    }
    let fn = try c.nestedContainer(keyedBy: FunctionKeys.self, forKey: .function)
    self = .function(name: try fn.decode(String.self, forKey: .name))
  }

  public func encode(to encoder: Encoder) throws {
    switch self {
    case .disabled:
      var c = encoder.singleValueContainer()
      try c.encode("none")
    case .auto:
      var c = encoder.singleValueContainer()
      try c.encode("auto")
    case .required:
      var c = encoder.singleValueContainer()
      try c.encode("required")
    case .function(let name):
      var c = encoder.container(keyedBy: CodingKeys.self)
      try c.encode("function", forKey: .type)
      var fn = c.nestedContainer(keyedBy: FunctionKeys.self, forKey: .function)
      try fn.encode(name, forKey: .name)
    }
  }

  private enum CodingKeys: String, CodingKey { case type, function }
  private enum FunctionKeys: String, CodingKey { case name }
}

extension JSONValue {
  /// The keys of an object, or none.
  package var objectKeys: [String] {
    if case .object(let fields) = self { return Array(fields.keys) }
    return []
  }
}
