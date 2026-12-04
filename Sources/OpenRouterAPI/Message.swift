import Foundation

/// One chat message of an ``OpenRouterChatRequest``.
///
/// - `system`, `user` (text, or parts: text and images, ``OpenRouterContentPart``),
///   `assistant` (text, plus ``toolCalls`` and ``reasoningDetails`` to replay
///   a step the model took), and `tool` (a function call's result, naming its
///   ``toolCallID``).
/// - Decodes losslessly: an entry whose fields the typed form cannot
///   reproduce byte for byte (an unknown field, a `null` content, a part
///   shape this package does not model) keeps the JSON as received in
///   ``raw`` and is sent exactly as it came.
public struct OpenRouterMessage: Sendable, Hashable, Codable {
  /// A message role. The four roles Chat Completions takes are constants;
  /// any other string decodes as itself.
  public struct Role: RawRepresentable, Sendable, Hashable, Codable {
    public var rawValue: String

    public init(rawValue: String) {
      self.rawValue = rawValue
    }

    public static let system = Role(rawValue: "system")
    public static let user = Role(rawValue: "user")
    public static let assistant = Role(rawValue: "assistant")
    public static let tool = Role(rawValue: "tool")

    public init(from decoder: Decoder) throws {
      rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
      var c = encoder.singleValueContainer()
      try c.encode(rawValue)
    }
  }

  public var role: Role
  /// Either a plain string or an array of content parts (for multimodal user messages).
  public var content: OpenRouterMessageContent?
  public var name: String?
  /// `tool_call_id`: on a `tool` message, the call this is the result of.
  public var toolCallID: String?
  /// `tool_calls`: on an `assistant` message, the calls the model made.
  public var toolCalls: [OpenRouterToolCall]?
  /// Plaintext reasoning to replay across tool turns.
  public var reasoning: String?
  /// `reasoning_details` as the model sent them, for providers that need
  /// them replayed (see ``OpenRouterResponseMessage/reasoningDetails``).
  public var reasoningDetails: [JSONValue]?
  /// Prompt-cache breakpoint. When set, `content` is sent as content parts and
  /// the last non-empty text part carries `cache_control` (providers cache the
  /// prompt up to and including that part). Empty content gets no breakpoint.
  public var cacheControl: OpenRouterCacheControl? = nil
  /// The message exactly as decoded, when its typed fields could not
  /// reproduce it. When set it is sent as is and the typed fields (``role``
  /// excepted, read from it) are not.
  public var raw: JSONValue? = nil

  public init(
    role: Role,
    content: OpenRouterMessageContent? = nil,
    name: String? = nil,
    toolCallID: String? = nil,
    toolCalls: [OpenRouterToolCall]? = nil,
    reasoning: String? = nil,
    reasoningDetails: [JSONValue]? = nil,
    cacheControl: OpenRouterCacheControl? = nil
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

  public static func system(_ text: String) -> OpenRouterMessage {
    .init(role: .system, content: .text(text))
  }

  public static func user(_ text: String) -> OpenRouterMessage {
    .init(role: .user, content: .text(text))
  }

  /// A user message of parts (text, image URLs including `data:` URLs).
  public static func user(_ parts: [OpenRouterContentPart]) -> OpenRouterMessage {
    .init(role: .user, content: .parts(parts))
  }

  public static func assistant(_ text: String) -> OpenRouterMessage {
    .init(role: .assistant, content: .text(text))
  }

  /// A function call's result.
  public static func tool(id: String, content: String) -> OpenRouterMessage {
    .init(role: .tool, content: .text(content), toolCallID: id)
  }

  /// A message sent exactly as `entry` (a JSON object with a `role`).
  public static func raw(_ entry: JSONValue) -> OpenRouterMessage {
    var message = OpenRouterMessage(role: Role(rawValue: entry.objectString("role") ?? ""))
    message.raw = entry
    return message
  }

  private enum CodingKeys: String, CodingKey {
    case role, content, name, reasoning
    case toolCallID = "tool_call_id"
    case toolCalls = "tool_calls"
    case reasoningDetails = "reasoning_details"
  }

  public init(from decoder: Decoder) throws {
    let entry = try JSONValue(from: decoder)
    guard case .object = entry else {
      throw DecodingError.dataCorrupted(
        .init(codingPath: decoder.codingPath, debugDescription: "A message must be a JSON object.")
      )
    }
    if let typed = try? Self.typed(from: decoder), JSONValue.encoded(typed) == entry {
      self = typed
    } else {
      self = .raw(entry)
    }
  }

  private static func typed(from decoder: Decoder) throws -> OpenRouterMessage {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    var message = OpenRouterMessage(
      role: try c.decode(Role.self, forKey: .role),
      name: try c.decodeIfPresent(String.self, forKey: .name),
      toolCallID: try c.decodeIfPresent(String.self, forKey: .toolCallID),
      toolCalls: try c.decodeIfPresent([OpenRouterToolCall].self, forKey: .toolCalls),
      reasoning: try c.decodeIfPresent(String.self, forKey: .reasoning),
      reasoningDetails: try c.decodeIfPresent([JSONValue].self, forKey: .reasoningDetails)
    )
    switch try c.decodeIfPresent(JSONValue.self, forKey: .content) {
    case nil:
      break
    case .string(let text)?:
      message.content = .text(text)
    case .array(let entries)?:
      // A breakpoint the encoder wrote (on the last non-empty text part only)
      // becomes `cacheControl` again; any other placement stays in the part,
      // which then reads as raw.
      let marked = entries.indices.filter { entries[$0].objectValue("cache_control") != nil }
      var parts = entries.map(OpenRouterContentPart.init(json:))
      if marked.count == 1, let index = marked.first,
        let control = entries[index].objectValue("cache_control").flatMap(
          OpenRouterCacheControl.init(json:))
      {
        var stripped = entries[index]
        stripped.removeObjectKey("cache_control")
        var candidate = parts
        candidate[index] = OpenRouterContentPart(json: stripped)
        let lastText = candidate.lastIndex {
          if case .text(let text) = $0 { return !text.isEmpty }
          return false
        }
        if lastText == index {
          parts = candidate
          message.cacheControl = control
        }
      }
      message.content = .parts(parts)
    default:
      throw DecodingError.dataCorruptedError(
        forKey: .content, in: c, debugDescription: "Unsupported message content")
    }
    return message
  }

  public func encode(to encoder: Encoder) throws {
    if let raw {
      try raw.encode(to: encoder)
      return
    }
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
public struct OpenRouterCacheControl: Sendable, Hashable, Codable {
  public var type: String
  /// `"5m"` (provider default) or `"1h"`; omitted when `nil`.
  public var ttl: String?

  public init(type: String = "ephemeral", ttl: String? = nil) {
    self.type = type
    self.ttl = ttl
  }

  init?(json: JSONValue) {
    guard case .object(let fields) = json, case .string(let type)? = fields["type"] else {
      return nil
    }
    var ttl: String?
    switch fields["ttl"] {
    case nil: ttl = nil
    case .string(let value)?: ttl = value
    default: return nil
    }
    guard Set(fields.keys).isSubset(of: ["type", "ttl"]) else { return nil }
    self.init(type: type, ttl: ttl)
  }
}

/// A content part sent with an optional `cache_control` next to its own keys.
package struct CacheablePart: Sendable, Hashable, Encodable {
  package var part: OpenRouterContentPart
  package var cacheControl: OpenRouterCacheControl?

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

extension OpenRouterMessageContent {
  /// The content as parts with `cacheControl` on its last non-empty text part,
  /// or `nil` when there is no such part.
  package func partsMarkingLastText(with cacheControl: OpenRouterCacheControl) -> [CacheablePart]? {
    let parts: [OpenRouterContentPart]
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

/// A message's `content`: one string, or a list of parts.
public enum OpenRouterMessageContent: Sendable, Hashable, Codable {
  case text(String)
  case parts([OpenRouterContentPart])

  public init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if let s = try? c.decode(String.self) {
      self = .text(s)
      return
    }
    if let parts = try? c.decode([OpenRouterContentPart].self) {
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

  public func encode(to encoder: Encoder) throws {
    var c = encoder.singleValueContainer()
    switch self {
    case .text(let s): try c.encode(s)
    case .parts(let parts): try c.encode(parts)
    }
  }

  /// The text of the content (text parts joined; other parts left out).
  public var textValue: String {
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

/// One part of a message's content.
public enum OpenRouterContentPart: Sendable, Hashable, Codable {
  /// `{"type":"text","text":…}`.
  case text(text: String)
  /// `{"type":"image_url","image_url":{"url":…,"detail":…}}`. `url` may be an
  /// `https:` URL or a `data:image/…;base64,…` URL.
  case imageURL(url: String, detail: String?)
  /// Any other part, sent exactly as given (a JSON object with a `type`).
  /// A part the typed cases cannot reproduce decodes as this.
  case raw(JSONValue)

  private enum CodingKeys: String, CodingKey {
    case type, text, imageURL = "image_url"
  }
  private enum ImageKeys: String, CodingKey {
    case url, detail
  }

  public init(from decoder: Decoder) throws {
    self.init(json: try JSONValue(from: decoder))
  }

  /// The typed part when it encodes back to `json`, else ``raw(_:)``.
  init(json: JSONValue) {
    var typed: OpenRouterContentPart?
    switch json.objectString("type") {
    case "text":
      typed = json.objectString("text").map { .text(text: $0) }
    case "image_url":
      if let image = json.objectValue("image_url"), let url = image.objectString("url") {
        typed = .imageURL(url: url, detail: image.objectString("detail"))
      }
    default:
      typed = nil
    }
    if let typed, JSONValue.encoded(typed) == json {
      self = typed
    } else {
      self = .raw(json)
    }
  }

  public func encode(to encoder: Encoder) throws {
    switch self {
    case .text(let text):
      var c = encoder.container(keyedBy: CodingKeys.self)
      try c.encode("text", forKey: .type)
      try c.encode(text, forKey: .text)
    case .imageURL(let url, let detail):
      var c = encoder.container(keyedBy: CodingKeys.self)
      try c.encode("image_url", forKey: .type)
      var img = c.nestedContainer(keyedBy: ImageKeys.self, forKey: .imageURL)
      try img.encode(url, forKey: .url)
      try img.encodeIfPresent(detail, forKey: .detail)
    case .raw(let value):
      try value.encode(to: encoder)
    }
  }
}

/// A function call on an assistant message, as the request replays it
/// (`{"id":…,"type":"function","function":{"name":…,"arguments":…}}`).
/// ``OpenRouterFunctionCall/toolCall`` builds one from a response.
public struct OpenRouterToolCall: Sendable, Hashable, Codable {
  public var id: String
  public var type: String
  public var function: Function

  public init(id: String, type: String = "function", function: Function) {
    self.id = id
    self.type = type
    self.function = function
  }

  /// The called function: its name and its arguments as JSON text.
  public struct Function: Sendable, Hashable, Codable {
    public var name: String
    public var arguments: String

    public init(name: String, arguments: String) {
      self.name = name
      self.arguments = arguments
    }
  }
}

// MARK: - JSON helpers

extension JSONValue {
  /// The string at `key` of an object, or `nil`.
  package func objectString(_ key: String) -> String? {
    if case .object(let fields) = self, case .string(let value)? = fields[key] { return value }
    return nil
  }

  /// The value at `key` of an object, or `nil` (also for a non-object).
  package func objectValue(_ key: String) -> JSONValue? {
    if case .object(let fields) = self { return fields[key] }
    return nil
  }

  package mutating func removeObjectKey(_ key: String) {
    if case .object(var fields) = self {
      fields.removeValue(forKey: key)
      self = .object(fields)
    }
  }
}
