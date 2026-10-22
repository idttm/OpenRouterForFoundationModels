import Foundation

/// OpenAI-compatible chat message for OpenRouter.
package struct Message: Sendable, Hashable, Codable {
  package enum Role: String, Sendable, Hashable, Codable {
    case system
    case user
    case assistant
    case tool
  }

  package var role: Role
  /// Either a plain string or an array of content parts (for multimodal user messages).
  package var content: MessageContent?
  package var name: String?
  package var toolCallID: String?
  package var toolCalls: [ToolCall]?
  /// Plaintext reasoning to replay across tool turns.
  package var reasoning: String?
  /// Structured reasoning details for providers that require them.
  package var reasoningDetails: [JSONValue]?
  /// Prompt-cache breakpoint. When set, `content` is sent as content parts and
  /// the last non-empty text part carries `cache_control` (providers cache the
  /// prompt up to and including that part). Empty content gets no breakpoint.
  package var cacheControl: CacheControl? = nil

  package init(
    role: Role,
    content: MessageContent? = nil,
    name: String? = nil,
    toolCallID: String? = nil,
    toolCalls: [ToolCall]? = nil,
    reasoning: String? = nil,
    reasoningDetails: [JSONValue]? = nil,
    cacheControl: CacheControl? = nil
  ) {
    self.role = role
    self.content = content
    self.name = name
    self.toolCallID = toolCallID
    self.toolCalls = toolCalls
    self.reasoning = reasoning
    self.reasoningDetails = reasoningDetails
    self.cacheControl = cacheControl
  }

  package static func system(_ text: String) -> Message {
    .init(role: .system, content: .text(text))
  }

  package static func user(_ text: String) -> Message {
    .init(role: .user, content: .text(text))
  }

  package static func assistant(_ text: String) -> Message {
    .init(role: .assistant, content: .text(text))
  }

  package static func tool(id: String, content: String) -> Message {
    .init(role: .tool, content: .text(content), toolCallID: id)
  }

  private enum CodingKeys: String, CodingKey {
    case role, content, name, reasoning
    case toolCallID = "tool_call_id"
    case toolCalls = "tool_calls"
    case reasoningDetails = "reasoning_details"
  }

  package func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(role, forKey: .role)
    if let cacheControl, let parts = content?.partsMarkingLastText(with: cacheControl) {
      try c.encode(parts, forKey: .content)
    } else {
      try c.encodeIfPresent(content, forKey: .content)
    }
    try c.encodeIfPresent(name, forKey: .name)
    try c.encodeIfPresent(toolCallID, forKey: .toolCallID)
    try c.encodeIfPresent(toolCalls, forKey: .toolCalls)
    try c.encodeIfPresent(reasoning, forKey: .reasoning)
    try c.encodeIfPresent(reasoningDetails, forKey: .reasoningDetails)
  }
}

/// A prompt-cache breakpoint (`cache_control`), as Anthropic, Gemini and Qwen
/// models on OpenRouter take it on a content part.
package struct CacheControl: Sendable, Hashable, Codable {
  package var type: String
  /// `"5m"` (provider default) or `"1h"`; omitted when `nil`.
  package var ttl: String?

  package init(type: String = "ephemeral", ttl: String? = nil) {
    self.type = type
    self.ttl = ttl
  }
}

/// A content part sent with an optional `cache_control` next to its own keys.
package struct CacheablePart: Sendable, Hashable, Encodable {
  package var part: ContentPart
  package var cacheControl: CacheControl?

  private enum CodingKeys: String, CodingKey {
    case cacheControl = "cache_control"
  }

  package func encode(to encoder: Encoder) throws {
    try part.encode(to: encoder)
    guard let cacheControl else { return }
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(cacheControl, forKey: .cacheControl)
  }
}

extension MessageContent {
  /// The content as parts with `cacheControl` on its last non-empty text part,
  /// or `nil` when there is no such part.
  package func partsMarkingLastText(with cacheControl: CacheControl) -> [CacheablePart]? {
    let parts: [ContentPart]
    switch self {
    case .text(let text): parts = [.text(text: text)]
    case .parts(let list): parts = list
    }
    let marked = parts.lastIndex {
      if case .text(let text) = $0 { return !text.isEmpty }
      return false
    }
    guard let marked else { return nil }
    return parts.indices.map {
      CacheablePart(part: parts[$0], cacheControl: $0 == marked ? cacheControl : nil)
    }
  }
}

package enum MessageContent: Sendable, Hashable, Codable {
  case text(String)
  case parts([ContentPart])

  package init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if let s = try? c.decode(String.self) {
      self = .text(s)
      return
    }
    if let parts = try? c.decode([ContentPart].self) {
      self = .parts(parts)
      return
    }
    // null content
    if c.decodeNil() {
      self = .text("")
      return
    }
    throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported message content")
  }

  package func encode(to encoder: Encoder) throws {
    var c = encoder.singleValueContainer()
    switch self {
    case .text(let s): try c.encode(s)
    case .parts(let parts): try c.encode(parts)
    }
  }

  package var textValue: String {
    switch self {
    case .text(let s): s
    case .parts(let parts):
      parts.compactMap {
        if case .text(let t) = $0 { return t }
        return nil
      }.joined()
    }
  }
}

package enum ContentPart: Sendable, Hashable, Codable {
  case text(text: String)
  case imageURL(url: String, detail: String?)

  private enum CodingKeys: String, CodingKey {
    case type, text, imageURL = "image_url"
  }
  private enum ImageKeys: String, CodingKey {
    case url, detail
  }

  package init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let type = try c.decode(String.self, forKey: .type)
    switch type {
    case "text":
      self = .text(text: try c.decode(String.self, forKey: .text))
    case "image_url":
      let img = try c.nestedContainer(keyedBy: ImageKeys.self, forKey: .imageURL)
      self = .imageURL(
        url: try img.decode(String.self, forKey: .url),
        detail: try img.decodeIfPresent(String.self, forKey: .detail)
      )
    default:
      self = .text(text: "")
    }
  }

  package func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .text(let text):
      try c.encode("text", forKey: .type)
      try c.encode(text, forKey: .text)
    case .imageURL(let url, let detail):
      try c.encode("image_url", forKey: .type)
      var img = c.nestedContainer(keyedBy: ImageKeys.self, forKey: .imageURL)
      try img.encode(url, forKey: .url)
      try img.encodeIfPresent(detail, forKey: .detail)
    }
  }
}

package struct ToolCall: Sendable, Hashable, Codable {
  package var id: String
  package var type: String
  package var function: FunctionCall

  package init(id: String, type: String = "function", function: FunctionCall) {
    self.id = id
    self.type = type
    self.function = function
  }
}

package struct FunctionCall: Sendable, Hashable, Codable {
  package var name: String
  package var arguments: String

  package init(name: String, arguments: String) {
    self.name = name
    self.arguments = arguments
  }
}
