import Foundation

/// Request body for `POST /api/v1/chat/completions`.
package struct ChatCompletionRequest: Sendable, Codable {
  package var model: String?
  package var messages: [Message]
  package var stream: Bool
  package var temperature: Double?
  package var topP: Double?
  package var topK: Int?
  package var maxTokens: Int?
  package var stop: [String]?
  package var seed: Int?
  package var tools: [ToolDefinition]?
  package var toolChoice: ToolChoice?
  /// `parallel_tool_calls`; `nil` leaves it to the provider.
  package var parallelToolCalls: Bool?
  package var responseFormat: ResponseFormat?
  package var models: [String]?
  package var route: String?
  package var provider: ProviderPreferences?
  package var plugins: [OpenRouterPlugin]?
  package var reasoning: ReasoningConfig?
  package var user: String?
  /// OpenRouter `session_id`: groups the requests of one conversation so they
  /// stick to one provider and reuse its prompt cache. Chosen by the host.
  package var sessionID: String?

  package init(
    model: String? = nil,
    messages: [Message],
    stream: Bool = true,
    temperature: Double? = nil,
    topP: Double? = nil,
    topK: Int? = nil,
    maxTokens: Int? = nil,
    stop: [String]? = nil,
    seed: Int? = nil,
    tools: [ToolDefinition]? = nil,
    toolChoice: ToolChoice? = nil,
    parallelToolCalls: Bool? = nil,
    responseFormat: ResponseFormat? = nil,
    models: [String]? = nil,
    route: String? = nil,
    provider: ProviderPreferences? = nil,
    plugins: [OpenRouterPlugin]? = nil,
    reasoning: ReasoningConfig? = nil,
    user: String? = nil,
    sessionID: String? = nil
  ) {
    self.model = model
    self.messages = messages
    self.stream = stream
    self.temperature = temperature
    self.topP = topP
    self.topK = topK
    self.maxTokens = maxTokens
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

  private enum CodingKeys: String, CodingKey {
    case model, messages, stream, temperature, stop, seed, tools, models, route, provider, plugins,
      reasoning, user
    case topP = "top_p"
    case topK = "top_k"
    case maxTokens = "max_tokens"
    case toolChoice = "tool_choice"
    case parallelToolCalls = "parallel_tool_calls"
    case responseFormat = "response_format"
    case sessionID = "session_id"
  }
}

package enum ResponseFormat: Sendable, Hashable, Codable {
  case jsonObject
  case jsonSchema(name: String, strict: Bool, schema: JSONValue)

  private enum CodingKeys: String, CodingKey {
    case type
    case jsonSchema = "json_schema"
  }
  private enum SchemaKeys: String, CodingKey {
    case name, strict, schema
  }

  package init(from decoder: Decoder) throws {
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

  package func encode(to encoder: Encoder) throws {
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
