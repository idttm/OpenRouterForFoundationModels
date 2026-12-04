import Foundation

/// Request body for `POST {baseURL}/chat/completions`.
///
/// Encoded with sorted keys and every field left `nil` omitted, so equal
/// values encode to the same bytes (a prompt-cache prefix depends on it); a
/// JSON Schema (a function tool's `parameters`, a `json_schema` response
/// format) keeps its `x-order` property order on the wire. ``encodedBody()``
/// returns exactly the bytes ``OpenRouterClient`` sends; a plain
/// `JSONEncoder` sorts every key instead.
///
/// Decoding with ``init(encodedBody:)`` is lossless for what this type
/// encodes: encode → decode → encode gives equal bytes, a schema's property
/// order included (it comes back as `x-order` hints). A plain `JSONDecoder`
/// keeps every value, but Foundation hands objects over unordered, so a
/// schema decoded that way is written with its properties sorted. A
/// message, content part or tool entry the typed cases cannot reproduce
/// decodes as a raw entry and is sent exactly as received.
///
/// ``OpenRouterClient`` sets ``stream`` itself: `false` for
/// ``OpenRouterClient/send(_:headers:deadline:)``.
public struct OpenRouterChatRequest: Sendable, Hashable, Codable {
  /// The model id; `nil` with ``models`` lets OpenRouter pick from that list.
  public var model: String?
  public var messages: [OpenRouterMessage]
  public var stream: Bool
  public var temperature: Double?
  public var topP: Double?
  public var topK: Int?
  /// `max_tokens`. Send this or ``maxCompletionTokens``, not both.
  public var maxTokens: Int?
  /// `max_completion_tokens`. Send this or ``maxTokens``, not both.
  public var maxCompletionTokens: Int?
  /// `max_tool_calls`: the most server-tool calls (web searches, for
  /// example) the request may make.
  public var maxToolCalls: Int?
  public var stop: [String]?
  public var seed: Int?
  public var tools: [OpenRouterTool]?
  public var toolChoice: OpenRouterToolChoice?
  /// `parallel_tool_calls`; `nil` leaves it to the provider.
  public var parallelToolCalls: Bool?
  public var responseFormat: OpenRouterResponseFormat?
  /// Fallback models, tried in order.
  public var models: [String]?
  public var route: String?
  public var provider: ProviderPreferences?
  public var plugins: [OpenRouterPlugin]?
  public var reasoning: OpenRouterReasoningConfig?
  public var user: String?
  /// OpenRouter `session_id`: groups the requests of one conversation so they
  /// stick to one provider and reuse its prompt cache. Chosen by the host.
  public var sessionID: String?

  public init(
    model: String? = nil,
    messages: [OpenRouterMessage],
    stream: Bool = true,
    temperature: Double? = nil,
    topP: Double? = nil,
    topK: Int? = nil,
    maxTokens: Int? = nil,
    stop: [String]? = nil,
    seed: Int? = nil,
    tools: [OpenRouterTool]? = nil,
    toolChoice: OpenRouterToolChoice? = nil,
    parallelToolCalls: Bool? = nil,
    responseFormat: OpenRouterResponseFormat? = nil,
    models: [String]? = nil,
    route: String? = nil,
    provider: ProviderPreferences? = nil,
    plugins: [OpenRouterPlugin]? = nil,
    reasoning: OpenRouterReasoningConfig? = nil,
    user: String? = nil,
    sessionID: String? = nil,
    maxCompletionTokens: Int? = nil,
    maxToolCalls: Int? = nil
  ) {
    self.model = model
    self.messages = messages
    self.stream = stream
    self.temperature = temperature
    self.topP = topP
    self.topK = topK
    self.maxTokens = maxTokens
    self.maxCompletionTokens = maxCompletionTokens
    self.maxToolCalls = maxToolCalls
    self.stop = stop
    self.seed = seed
    self.tools = tools
    self.toolChoice = toolChoice
    self.parallelToolCalls = parallelToolCalls
    self.responseFormat = responseFormat
    self.models = models
    self.route = route
    self.provider = provider
    self.plugins = plugins
    self.reasoning = reasoning
    self.user = user
    self.sessionID = sessionID
  }

  /// The body bytes ``OpenRouterClient`` sends for this request as it is
  /// (``stream`` included): sorted keys, schemas in their declared property
  /// order.
  public func encodedBody() throws -> Data {
    try RequestBodyEncoder.encode(self)
  }

  private enum CodingKeys: String, CodingKey {
    case model, messages, stream, temperature, stop, seed, tools, models, route, provider, plugins,
      reasoning, user
    case topP = "top_p"
    case topK = "top_k"
    case maxTokens = "max_tokens"
    case maxCompletionTokens = "max_completion_tokens"
    case maxToolCalls = "max_tool_calls"
    case toolChoice = "tool_choice"
    case parallelToolCalls = "parallel_tool_calls"
    case responseFormat = "response_format"
    case sessionID = "session_id"
  }
}

/// The request's `response_format`: JSON mode, or a JSON Schema the answer
/// must follow.
public enum OpenRouterResponseFormat: Sendable, Hashable, Codable {
  case jsonObject
  case jsonSchema(name: String, strict: Bool, schema: JSONValue)

  private enum CodingKeys: String, CodingKey {
    case type
    case jsonSchema = "json_schema"
  }
  private enum SchemaKeys: String, CodingKey {
    case name, strict, schema
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let type = try c.decode(String.self, forKey: .type)
    switch type {
    case "json_object":
      self = .jsonObject
    case "json_schema":
      let s = try c.nestedContainer(keyedBy: SchemaKeys.self, forKey: .jsonSchema)
      self = .jsonSchema(
        name: try s.decode(String.self, forKey: .name),
        strict: try s.decodeIfPresent(Bool.self, forKey: .strict) ?? true,
        schema: try s.decode(JSONValue.self, forKey: .schema)
      )
    default:
      self = .jsonObject
    }
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .jsonObject:
      try c.encode("json_object", forKey: .type)
    case .jsonSchema(let name, let strict, let schema):
      try c.encode("json_schema", forKey: .type)
      var s = c.nestedContainer(keyedBy: SchemaKeys.self, forKey: .jsonSchema)
      try s.encode(name, forKey: .name)
      try s.encode(strict, forKey: .strict)
      // Schemas keep their property order on the wire (see `OrderedSchema`).
      try s.encode(OrderedSchema(schema), forKey: .schema)
    }
  }
}
