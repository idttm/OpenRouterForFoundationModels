import Foundation

/// A non-streamed chat completion as ``OpenRouterClient`` decodes it.
///
/// Decoding is lenient where a provider may differ: an unknown annotation
/// type, content part or tool-call type, a malformed `usage`, or a message
/// field of an unexpected shape never makes the whole response fail.
///
/// The conveniences (``text``, ``functionCalls``, ``citations``, …) read the
/// first choice: Chat Completions returns one unless asked for more. Each
/// ``Choice`` has the same helpers.
public struct OpenRouterChatResponse: Sendable, Hashable, Decodable {
  /// The generation id (`id`).
  public var id: String?
  /// The model that served the request (`model`), which may differ from the
  /// one asked for (a fallback in ``OpenRouterChatRequest/models``, `openrouter/auto`).
  public var model: String?
  public var choices: [Choice]
  public var usage: OpenRouterUsage?
  /// A top-level `error` object. ``OpenRouterClient`` throws it as an
  /// ``OpenRouterAPIError`` instead of returning the response.
  public var error: OpenRouterResponseError?

  public init(
    id: String? = nil,
    model: String? = nil,
    choices: [Choice],
    usage: OpenRouterUsage? = nil,
    error: OpenRouterResponseError? = nil
  ) {
    self.id = id
    self.model = model
    self.choices = choices
    self.usage = usage
    self.error = error
  }

  /// One `choices[]` entry.
  public struct Choice: Sendable, Hashable, Decodable {
    public var index: Int?
    public var message: OpenRouterResponseMessage?
    /// `finish_reason` as sent.
    public var rawFinishReason: String?
    /// `native_finish_reason`: the provider's own reason, as sent.
    public var nativeFinishReason: String?
    /// An `error` object on the choice. ``OpenRouterClient`` throws it.
    public var error: OpenRouterResponseError?

    public init(
      index: Int? = nil,
      message: OpenRouterResponseMessage? = nil,
      rawFinishReason: String? = nil,
      nativeFinishReason: String? = nil,
      error: OpenRouterResponseError? = nil
    ) {
      self.index = index
      self.message = message
      self.rawFinishReason = rawFinishReason
      self.nativeFinishReason = nativeFinishReason
      self.error = error
    }

    private enum CodingKeys: String, CodingKey {
      case index, message, error
      case finishReason = "finish_reason"
      case nativeFinishReason = "native_finish_reason"
    }

    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      index = try? c.decodeIfPresent(Int.self, forKey: .index)
      message = try? c.decodeIfPresent(OpenRouterResponseMessage.self, forKey: .message)
      rawFinishReason = try? c.decodeIfPresent(String.self, forKey: .finishReason)
      nativeFinishReason = try? c.decodeIfPresent(String.self, forKey: .nativeFinishReason)
      error = try? c.decodeIfPresent(OpenRouterResponseError.self, forKey: .error)
    }

    /// ``rawFinishReason``, typed.
    public var finishReason: OpenRouterFinishReason? {
      rawFinishReason.map(OpenRouterFinishReason.init(rawValue:))
    }

    /// The message text; `nil` when the message had no content.
    public var text: String? { message?.content }

    /// The message's `refusal`, when the model declined.
    public var refusal: String? { message?.refusal }

    /// Whether the choice ended in a way that can leave a call cut off:
    /// `length`, `content_filter`, `error`, or an `error` object.
    public var endedEarly: Bool {
      if error != nil { return true }
      switch finishReason {
      case .length?, .contentFilter?, .error?: return true
      default: return false
      }
    }

    /// The function calls that are safe to run, in order: a call with an id
    /// and a name, in a choice that did not end early (``endedEarly``), whose
    /// arguments are a complete JSON object (an `arguments` string that is
    /// empty or only spaces reads as `{}`; a call whose `arguments` is absent
    /// or `null` is unfinished, never run with defaults the model did not
    /// send). Arguments the provider sent as an object are its JSON text with
    /// every number exactly as received; one that cannot be written exactly
    /// (an integer of more than 38 digits) makes the call unfinished.
    /// Run them, then send ``assistantMessage`` and each call's
    /// ``OpenRouterFunctionCall/output(_:)`` in the next request.
    ///
    /// Every other call with an id and a name is in
    /// ``unfinishedFunctionCalls``. A call without an id is in neither list
    /// and is never given one.
    public var functionCalls: [OpenRouterFunctionCall] {
      OpenRouterFunctionCall.split(self).runnable
    }

    /// The calls that must not be run: cut off (``endedEarly``), without
    /// arguments, or with arguments that are not a complete JSON object (or
    /// not exact). For logging or counting.
    public var unfinishedFunctionCalls: [OpenRouterFunctionCall] {
      OpenRouterFunctionCall.split(self).unfinished
    }

    /// The sources the message cites (`url_citation` annotations), one per
    /// URL, in the order received.
    public var citations: [OpenRouterCitation] {
      OpenRouterCitation.citations(in: message)
    }

    /// The assistant message to put back in the conversation before the
    /// calls' results: the text, the runnable ``functionCalls`` as
    /// `tool_calls`, and `reasoning_details` as received (some providers need
    /// them replayed with the calls).
    public var assistantMessage: OpenRouterMessage {
      let calls = functionCalls.map(\.toolCall)
      let content: OpenRouterMessageContent?
      if let text, !text.isEmpty {
        content = .text(text)
      } else {
        content = calls.isEmpty ? .text("") : nil
      }
      return OpenRouterMessage(
        role: .assistant,
        content: content,
        toolCalls: calls.isEmpty ? nil : calls,
        reasoningDetails: message?.reasoningDetails
      )
    }
  }

  private enum CodingKeys: String, CodingKey {
    case id, model, choices, usage, error
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    error = try? c.decodeIfPresent(OpenRouterResponseError.self, forKey: .error)
    id = try? c.decodeIfPresent(String.self, forKey: .id)
    model = try? c.decodeIfPresent(String.self, forKey: .model)
    usage = try? c.decodeIfPresent(OpenRouterUsage.self, forKey: .usage)
    if error != nil {
      choices = (try? c.decodeIfPresent([Choice].self, forKey: .choices)) ?? []
    } else {
      choices = try c.decode([Choice].self, forKey: .choices)
    }
  }

  // MARK: First-choice conveniences

  /// The first choice, when there is one.
  public var firstChoice: Choice? { choices.first }
  /// The first choice's text.
  public var text: String? { firstChoice?.text }
  /// The first choice's refusal.
  public var refusal: String? { firstChoice?.refusal }
  /// The first choice's finish reason, typed.
  public var finishReason: OpenRouterFinishReason? { firstChoice?.finishReason }
  /// The first choice's `finish_reason` as sent.
  public var rawFinishReason: String? { firstChoice?.rawFinishReason }
  /// The first choice's `native_finish_reason` as sent.
  public var nativeFinishReason: String? { firstChoice?.nativeFinishReason }
  /// The first choice's runnable calls (see ``Choice/functionCalls``).
  public var functionCalls: [OpenRouterFunctionCall] { firstChoice?.functionCalls ?? [] }
  /// The first choice's calls that must not run (see
  /// ``Choice/unfinishedFunctionCalls``).
  public var unfinishedFunctionCalls: [OpenRouterFunctionCall] {
    firstChoice?.unfinishedFunctionCalls ?? []
  }
  /// The first choice's citations (see ``Choice/citations``).
  public var citations: [OpenRouterCitation] { firstChoice?.citations ?? [] }
  /// The first choice's `reasoning_details`, as received.
  public var reasoningDetails: [JSONValue]? { firstChoice?.message?.reasoningDetails }
  /// The first choice's replay message (see ``Choice/assistantMessage``).
  public var assistantMessage: OpenRouterMessage? { firstChoice?.assistantMessage }

  /// The first `error` object of the body (top level, then each choice), as
  /// the error ``OpenRouterClient`` throws for it.
  package var embeddedError: OpenRouterAPIError? {
    if let error { return error.apiError(fallback: "OpenRouter reported an error.") }
    for choice in choices {
      if let error = choice.error {
        return error.apiError(fallback: "OpenRouter reported a choice error.")
      }
    }
    return nil
  }
}

/// Why a choice ended.
public enum OpenRouterFinishReason: Sendable, Hashable {
  case stop
  case length
  case toolCalls
  case contentFilter
  case error
  /// Any other value, as sent.
  case other(String)

  /// Reads a `finish_reason` (case and surrounding spaces ignored).
  public init(rawValue: String) {
    switch rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "stop": self = .stop
    case "length": self = .length
    case "tool_calls": self = .toolCalls
    case "content_filter": self = .contentFilter
    case "error": self = .error
    default: self = .other(rawValue)
    }
  }
}

/// An `error` object inside a 200 body (top level or on a choice).
public struct OpenRouterResponseError: Sendable, Hashable, Decodable {
  public var message: String?
  /// The code as text (numeric codes too, never taken for an HTTP status).
  public var code: String?
  /// `metadata` as received (provider name, the provider's raw error).
  public var metadata: JSONValue?

  public init(message: String? = nil, code: String? = nil, metadata: JSONValue? = nil) {
    self.message = message
    self.code = code
    self.metadata = metadata
  }

  private enum CodingKeys: String, CodingKey { case message, code, metadata }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    message = try? c.decodeIfPresent(String.self, forKey: .message)
    metadata = try? c.decodeIfPresent(JSONValue.self, forKey: .metadata)
    switch try? c.decodeIfPresent(JSONValue.self, forKey: .code) {
    case .string(let value)?: code = value
    case .number(let value)?: code = Int(exactly: value).map(String.init) ?? String(value)
    default: code = nil
    }
  }

  package func apiError(fallback: String) -> OpenRouterAPIError {
    let text = message?.trimmingCharacters(in: .whitespacesAndNewlines)
    return OpenRouterAPIError(
      message: text?.isEmpty == false ? text! : fallback,
      code: code,
      metadata: metadata?.stringMap
    )
  }
}

/// A choice's `message`, as received.
public struct OpenRouterResponseMessage: Sendable, Hashable, Decodable {
  public var role: String?
  /// The text: `content` when it is a string, the joined text parts when it
  /// is a list of parts, `nil` for `null` or no content.
  public var content: String?
  /// `refusal`, when the model declined.
  public var refusal: String?
  /// `tool_calls` as received (entries that are not objects left out).
  public var toolCalls: [OpenRouterResponseToolCall]?
  /// `reasoning`: the plaintext reasoning, when the provider returns it.
  public var reasoning: String?
  /// `reasoning_details` as received, for replay
  /// (``OpenRouterMessage/reasoningDetails``).
  public var reasoningDetails: [JSONValue]?
  /// `annotations` as received (any type).
  public var annotations: [OpenRouterAnnotation]?

  public init(
    role: String? = "assistant",
    content: String? = nil,
    refusal: String? = nil,
    toolCalls: [OpenRouterResponseToolCall]? = nil,
    reasoning: String? = nil,
    reasoningDetails: [JSONValue]? = nil,
    annotations: [OpenRouterAnnotation]? = nil
  ) {
    self.role = role
    self.content = content
    self.refusal = refusal
    self.toolCalls = toolCalls
    self.reasoning = reasoning
    self.reasoningDetails = reasoningDetails
    self.annotations = annotations
  }

  private enum CodingKeys: String, CodingKey {
    case role, content, refusal, reasoning, annotations
    case toolCalls = "tool_calls"
    case reasoningDetails = "reasoning_details"
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    role = try? c.decodeIfPresent(String.self, forKey: .role)
    switch try? c.decodeIfPresent(JSONValue.self, forKey: .content) {
    case .string(let text)?:
      content = text
    case .array(let parts)?:
      let texts = parts.compactMap { $0.objectString("type") == "text" ? $0.objectString("text") : nil }
      content = texts.isEmpty ? nil : texts.joined()
    default:
      content = nil
    }
    refusal = try? c.decodeIfPresent(String.self, forKey: .refusal)
    reasoning = try? c.decodeIfPresent(String.self, forKey: .reasoning)
    if case .array(let details)? = try? c.decodeIfPresent(JSONValue.self, forKey: .reasoningDetails) {
      reasoningDetails = details
    }
    if case .array(let calls)? = try? c.decodeIfPresent(JSONValue.self, forKey: .toolCalls) {
      // The same entries again, for object-valued arguments with their numbers
      // exact (`JSONValue` reads every number as a `Double`).
      let exact = (try? c.decodeIfPresent([ExactToolCallArguments].self, forKey: .toolCalls)) ?? nil
      toolCalls = calls.indices.compactMap { index in
        let entry = exact.flatMap { $0.indices.contains(index) ? $0[index] : nil }
        return OpenRouterResponseToolCall(json: calls[index], exact: entry)
      }
    }
    if case .array(let entries)? = try? c.decodeIfPresent(JSONValue.self, forKey: .annotations) {
      annotations = entries.compactMap(OpenRouterAnnotation.init(json:))
    }
  }
}

/// One `tool_calls[]` entry of a response message, as received.
public struct OpenRouterResponseToolCall: Sendable, Hashable {
  public var index: Int?
  /// `id`; `nil` when the provider sent none (such a call is never run).
  public var id: String?
  /// `type` (`"function"`); `nil` when absent.
  public var type: String?
  /// `function.name`.
  public var name: String?
  /// `function.arguments` as JSON text: a string as sent, an object as its
  /// JSON text with sorted keys and every number exactly as received; `nil`
  /// when absent or `null`.
  public var arguments: String?
  /// `false` when object-valued arguments hold a number this package cannot
  /// write exactly: ``arguments`` is then only an approximation, and the
  /// call is never runnable.
  var argumentsAreExact = true

  public init(
    index: Int? = nil, id: String?, type: String? = "function", name: String?, arguments: String?
  ) {
    self.index = index
    self.id = id
    self.type = type
    self.name = name
    self.arguments = arguments
  }

  init?(json: JSONValue, exact: ExactToolCallArguments? = nil) {
    guard case .object(let fields) = json else { return nil }
    if case .number(let number)? = fields["index"] { index = Int(exactly: number) }
    id = json.objectString("id")
    type = json.objectString("type")
    let function = json.objectValue("function")
    name = function?.objectString("name")
    switch function?.objectValue("arguments") {
    case .string(let text)?:
      arguments = text
    case let value? where value != .null:
      if let text = exact?.exactText {
        arguments = text
      } else {
        arguments = value.sortedJSONText
        argumentsAreExact = false
      }
    default:
      arguments = nil
    }
  }
}

/// A function call the model made, for the host to run (see
/// ``OpenRouterChatResponse/Choice/functionCalls``).
public struct OpenRouterFunctionCall: Sendable, Hashable {
  /// The call id its result must name (`tool_call_id`).
  public var id: String
  public var name: String
  /// The arguments as JSON text. For a runnable call: a complete JSON object
  /// (`{}` for an empty string; an object the provider sent as an object is
  /// its JSON text with sorted keys, every number exactly as received). An
  /// unfinished call without arguments has `""`.
  public var arguments: String

  public init(id: String, name: String, arguments: String) {
    self.id = id
    self.name = name
    self.arguments = arguments
  }

  /// The arguments parsed; `nil` when they are not JSON. ``JSONValue`` holds
  /// numbers as `Double`: an integer beyond 2^53 is exact only in
  /// ``arguments``.
  public var argumentsJSON: JSONValue? { JSONValue.parsed(arguments) }

  /// The call as the `tool_calls` entry of an assistant message.
  public var toolCall: OpenRouterToolCall {
    OpenRouterToolCall(id: id, function: .init(name: name, arguments: arguments))
  }

  /// The host's result for this call, as a `tool` message.
  public func output(_ text: String) -> OpenRouterMessage {
    .tool(id: id, content: text)
  }

  static func split(
    _ choice: OpenRouterChatResponse.Choice
  ) -> (runnable: [OpenRouterFunctionCall], unfinished: [OpenRouterFunctionCall]) {
    var runnable: [OpenRouterFunctionCall] = []
    var unfinished: [OpenRouterFunctionCall] = []
    let early = choice.endedEarly
    for call in choice.message?.toolCalls ?? [] {
      guard call.type == nil || call.type == "function",
        let id = call.id, !id.isEmpty, let name = call.name, !name.isEmpty
      else { continue }
      // No `arguments` at all (absent or null) is an unfinished call: only a
      // present, empty string means "no arguments".
      guard let raw = call.arguments else {
        unfinished.append(OpenRouterFunctionCall(id: id, name: name, arguments: ""))
        continue
      }
      let isEmpty = raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      let complete = call.argumentsAreExact && (isEmpty || Self.isJSONObject(raw))
      let found = OpenRouterFunctionCall(id: id, name: name, arguments: isEmpty ? "{}" : raw)
      if complete && !early {
        runnable.append(found)
      } else {
        unfinished.append(found)
      }
    }
    return (runnable, unfinished)
  }

  private static func isJSONObject(_ text: String) -> Bool {
    guard let data = text.data(using: .utf8),
      let object = try? JSONSerialization.jsonObject(with: data)
    else { return false }
    return object is [String: Any]
  }
}

// MARK: - Annotations and citations

/// One `annotations[]` entry of a response message. A `url_citation`'s
/// fields are read; any other type keeps only ``type`` and ``raw``.
public struct OpenRouterAnnotation: Sendable, Hashable {
  /// `"url_citation"`, or another type, as sent.
  public var type: String?
  public var url: String?
  public var title: String?
  /// `content`: the cited passage, when the provider sends one.
  public var content: String?
  /// `start_index` as sent.
  public var startIndex: Int?
  /// `end_index` as sent.
  public var endIndex: Int?
  /// The first present of `published_date`, `publishedDate` and `date`, as
  /// received (a non-string value as its JSON text).
  public var publishedDate: String?
  /// The whole entry as received.
  public var raw: JSONValue

  init?(json: JSONValue) {
    guard case .object = json else { return nil }
    raw = json
    type = json.objectString("type")
    guard type == "url_citation", let citation = json.objectValue("url_citation") else {
      return
    }
    url = citation.objectString("url")
    title = citation.objectString("title")
    content = citation.objectString("content")
    startIndex = citation.objectValue("start_index")?.exactInt
    endIndex = citation.objectValue("end_index")?.exactInt
    for key in ["published_date", "publishedDate", "date"] {
      switch citation.objectValue(key) {
      case nil, .null?: continue
      case .string(let text)?: publishedDate = text
      case let value?: publishedDate = value.sortedJSONText
      }
      break
    }
  }
}

/// A source the answer cites: a `url_citation` annotation of its message.
///
/// **Units.** ``range`` counts Unicode scalars (code points) of the choice's
/// text (``OpenRouterChatResponse/Choice/text``). Which unit OpenRouter
/// itself counts `start_index` / `end_index` in is not verified in this
/// repository: a host that knows it can use ``startIndex`` and ``endIndex``
/// (the numbers as sent) and apply them itself.
public struct OpenRouterCitation: Sendable, Hashable {
  public var url: String
  public var title: String?
  /// The cited passage, when the provider sent one.
  public var content: String?
  /// The publication date as received (see ``OpenRouterAnnotation/publishedDate``).
  public var publishedDate: String?
  /// The cited span of the text, in Unicode scalars; `nil` when no span was
  /// sent or the span does not fit inside the text (never a wrong range).
  public var range: Range<Int>?
  /// `start_index` as sent.
  public var startIndex: Int?
  /// `end_index` as sent.
  public var endIndex: Int?

  public init(
    url: String,
    title: String? = nil,
    content: String? = nil,
    publishedDate: String? = nil,
    range: Range<Int>? = nil,
    startIndex: Int? = nil,
    endIndex: Int? = nil
  ) {
    self.url = url
    self.title = title
    self.content = content
    self.publishedDate = publishedDate
    self.range = range
    self.startIndex = startIndex
    self.endIndex = endIndex
  }

  /// The `url_citation`s of `message`, one per URL, in the order received
  /// (the first citation of a URL is the one kept).
  static func citations(in message: OpenRouterResponseMessage?) -> [OpenRouterCitation] {
    guard let message else { return [] }
    let length = (message.content ?? "").unicodeScalars.count
    var seen: Set<String> = []
    var result: [OpenRouterCitation] = []
    for annotation in message.annotations ?? [] where annotation.type == "url_citation" {
      guard let url = annotation.url, !url.isEmpty, seen.insert(url).inserted else { continue }
      var range: Range<Int>?
      if let start = annotation.startIndex, let end = annotation.endIndex,
        start >= 0, start <= end, end <= length
      {
        range = start..<end
      }
      result.append(
        OpenRouterCitation(
          url: url,
          title: annotation.title,
          content: annotation.content,
          publishedDate: annotation.publishedDate,
          range: range,
          startIndex: annotation.startIndex,
          endIndex: annotation.endIndex
        ))
    }
    return result
  }
}

// MARK: - Usage

/// `usage` of a chat completion, as received. Every field is optional: a
/// provider may leave any of them out.
public struct OpenRouterUsage: Sendable, Hashable, Decodable {
  /// `prompt_tokens` (or `input_tokens`).
  public var promptTokens: Int?
  /// `completion_tokens` (or `output_tokens`).
  public var completionTokens: Int?
  /// `total_tokens`.
  public var totalTokens: Int?
  /// `cost`, in credits (US dollars).
  public var cost: Double?
  /// `is_byok`: the request ran on the account's own provider key.
  public var isBYOK: Bool?
  /// `prompt_tokens_details.cached_tokens`: prompt tokens read from cache.
  public var cachedTokens: Int?
  /// `prompt_tokens_details.cache_write_tokens`: prompt tokens written to cache.
  public var cacheWriteTokens: Int?
  /// `completion_tokens_details.reasoning_tokens`.
  public var reasoningTokens: Int?
  /// `cost_details.upstream_inference_cost`: what the provider charged
  /// (billed to the key owner on a BYOK request).
  public var upstreamInferenceCost: Double?
  /// `server_tool_use.web_search_requests`: the web searches OpenRouter ran.
  public var webSearchRequests: Int?
  /// `server_tool_use_details.tool_calls_executed`: the server-tool calls
  /// OpenRouter ran.
  public var toolCallsExecuted: Int?

  public init(
    promptTokens: Int? = nil,
    completionTokens: Int? = nil,
    totalTokens: Int? = nil,
    cost: Double? = nil,
    isBYOK: Bool? = nil,
    cachedTokens: Int? = nil,
    cacheWriteTokens: Int? = nil,
    reasoningTokens: Int? = nil,
    upstreamInferenceCost: Double? = nil,
    webSearchRequests: Int? = nil,
    toolCallsExecuted: Int? = nil
  ) {
    self.promptTokens = promptTokens
    self.completionTokens = completionTokens
    self.totalTokens = totalTokens
    self.cost = cost
    self.isBYOK = isBYOK
    self.cachedTokens = cachedTokens
    self.cacheWriteTokens = cacheWriteTokens
    self.reasoningTokens = reasoningTokens
    self.upstreamInferenceCost = upstreamInferenceCost
    self.webSearchRequests = webSearchRequests
    self.toolCallsExecuted = toolCallsExecuted
  }

  public init(from decoder: Decoder) throws {
    let usage = try JSONValue(from: decoder)
    guard case .object = usage else {
      throw DecodingError.dataCorrupted(
        .init(codingPath: decoder.codingPath, debugDescription: "usage must be an object"))
    }
    func int(_ value: JSONValue?) -> Int? { value?.exactInt }
    func double(_ value: JSONValue?) -> Double? {
      if case .number(let number)? = value { return number }
      return nil
    }
    promptTokens = int(usage.objectValue("prompt_tokens")) ?? int(usage.objectValue("input_tokens"))
    completionTokens =
      int(usage.objectValue("completion_tokens")) ?? int(usage.objectValue("output_tokens"))
    totalTokens = int(usage.objectValue("total_tokens"))
    cost = double(usage.objectValue("cost"))
    if case .bool(let flag)? = usage.objectValue("is_byok") { isBYOK = flag }
    let prompt = usage.objectValue("prompt_tokens_details")
    cachedTokens = int(prompt?.objectValue("cached_tokens"))
    cacheWriteTokens = int(prompt?.objectValue("cache_write_tokens"))
    reasoningTokens = int(
      usage.objectValue("completion_tokens_details")?.objectValue("reasoning_tokens"))
    upstreamInferenceCost = double(
      usage.objectValue("cost_details")?.objectValue("upstream_inference_cost"))
    webSearchRequests = int(
      usage.objectValue("server_tool_use")?.objectValue("web_search_requests"))
    toolCallsExecuted = int(
      usage.objectValue("server_tool_use_details")?.objectValue("tool_calls_executed"))
  }
}

// MARK: - HTTP reply

/// A decoded body with the HTTP facts of the reply it came in.
public struct OpenRouterHTTPReply<Body: Sendable>: Sendable {
  public var body: Body
  /// The HTTP status; `nil` when the transport returned a non-HTTP response.
  public var statusCode: Int?
  /// The response headers as received. Header names keep the transport's
  /// spelling: look them up with ``header(_:)``.
  public var headers: [String: String]

  public init(body: Body, statusCode: Int?, headers: [String: String]) {
    self.body = body
    self.statusCode = statusCode
    self.headers = headers
  }

  /// The value of header `name`, matched without regard to case.
  public func header(_ name: String) -> String? {
    if let exact = headers[name] { return exact }
    let wanted = name.lowercased()
    return headers.first { $0.key.lowercased() == wanted }?.value
  }
}

extension OpenRouterHTTPReply: CustomStringConvertible, CustomDebugStringConvertible,
  CustomReflectable
{
  /// The status and the header names; never a header's value (a relay's
  /// cookie, for example) or the body.
  public var description: String {
    let status = statusCode.map(String.init) ?? "nil"
    return "OpenRouterHTTPReply(statusCode: \(status), headerNames: [\(headerNames.joined(separator: ", "))])"
  }

  public var debugDescription: String { description }

  /// What `dump` and debuggers show: the same as ``description``.
  public var customMirror: Mirror {
    Mirror(
      self,
      children: ["statusCode": statusCode as Any, "headerNames": headerNames],
      displayStyle: .struct
    )
  }

  private var headerNames: [String] {
    headers.keys.sorted { $0.lowercased() < $1.lowercased() }
  }
}

extension OpenRouterHTTPReply: Equatable where Body: Equatable {}
extension OpenRouterHTTPReply: Hashable where Body: Hashable {}

// MARK: - JSON helpers

extension JSONValue {
  /// A number that is an exact integer, else `nil`.
  package var exactInt: Int? {
    if case .number(let number) = self { return Int(exactly: number) }
    return nil
  }

  /// Compact JSON text with sorted keys.
  package var sortedJSONText: String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    guard let data = try? encoder.encode(self), let text = String(data: data, encoding: .utf8)
    else { return "null" }
    return text
  }
}
