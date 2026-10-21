import Foundation
import OpenRouterAPI

// MARK: - Public transport seam

/// The HTTP layer an ``OpenRouterExecutor`` talks through.
///
/// Production uses `URLSession`. Supply your own transport to run a real
/// `LanguageModelSession` against scripted responses without a network (see
/// ``ScriptedOpenRouterTransport``), or to route traffic through your own
/// networking stack.
///
/// The executor still validates the base URL, builds the request body, and
/// attaches the headers it would send in production, so a transport sees the
/// exact `URLRequest` (URL, headers, JSON body) OpenRouter would receive.
public protocol OpenRouterHTTPTransport: Sendable {
  /// Plain request/response (used by the `/models` catalog).
  func data(for request: URLRequest) async throws -> (Data, URLResponse)

  /// Streaming request. Return the raw response body as bytes (SSE `data:`
  /// frames for chat completions) together with the HTTP response.
  func bytes(
    for request: URLRequest
  ) async throws -> (AsyncThrowingStream<UInt8, Error>, URLResponse)
}

/// A transport carried inside ``OpenRouterExecutor/Configuration``.
///
/// The configuration must stay `Hashable`, while a transport is an arbitrary
/// value; this handle gives it an identity. Two handles are equal only when
/// they were created by the same `init`, so every model value that shares a
/// handle shares one executor, and a new handle gets a new executor.
public struct OpenRouterTransportHandle: Hashable, Sendable {
  private let identity: UUID
  /// The wrapped transport.
  public let transport: any OpenRouterHTTPTransport

  public init(_ transport: any OpenRouterHTTPTransport) {
    self.identity = UUID()
    self.transport = transport
  }

  public static func == (lhs: OpenRouterTransportHandle, rhs: OpenRouterTransportHandle) -> Bool {
    lhs.identity == rhs.identity
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(identity)
  }
}

/// Adapts a public transport to the package-internal client seam.
struct HostTransportAdapter: HTTPTransport {
  let base: any OpenRouterHTTPTransport

  func data(for request: URLRequest) async throws -> (Data, URLResponse) {
    try await base.data(for: request)
  }

  func bytes(
    for request: URLRequest
  ) async throws -> (AsyncThrowingStream<UInt8, Error>, URLResponse) {
    try await base.bytes(for: request)
  }
}

// MARK: - Scripted transport for host tests

/// A finite, scripted transport for tests: replies are served in order and
/// every request the executor sends is recorded.
///
/// ```swift
/// @_spi(Testing) import OpenRouterForFoundationModels
///
/// let transport = ScriptedOpenRouterTransport(replies: [
///   .sse(["{\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}"]),
/// ])
/// let model = OpenRouterLanguageModel(
///   name: "openai/gpt-5-mini",
///   auth: .apiKey("test"),
///   transport: transport
/// )
/// let session = LanguageModelSession(model: model)
/// _ = try await session.respond(to: "Hello")
/// let body = try await transport.requestJSON(at: 0)  // [String: Any] of the chat body
/// ```
@_spi(Testing)
public actor ScriptedOpenRouterTransport: OpenRouterHTTPTransport {
  /// One scripted HTTP reply.
  public struct Reply: Sendable {
    public var statusCode: Int
    public var headers: [String: String]
    public var body: Data

    public init(statusCode: Int = 200, headers: [String: String] = [:], body: Data) {
      self.statusCode = statusCode
      self.headers = headers
      self.body = body
    }

    /// A `200` SSE stream: each payload becomes one `data:` frame, followed by
    /// `data: [DONE]`. Payloads are raw chunk JSON objects.
    public static func sse(_ payloads: [String], headers: [String: String] = [:]) -> Reply {
      var text = ""
      for payload in payloads {
        text += "data: \(payload)\n\n"
      }
      text += "data: [DONE]\n\n"
      return Reply(statusCode: 200, headers: headers, body: Data(text.utf8))
    }

    /// An HTTP error with an OpenRouter-style JSON body.
    public static func error(
      status: Int,
      body: String,
      headers: [String: String] = [:]
    ) -> Reply {
      Reply(statusCode: status, headers: headers, body: Data(body.utf8))
    }
  }

  /// Thrown when the executor asks for more replies than were scripted.
  public struct RepliesExhausted: Error, Sendable {
    public let requestCount: Int
  }

  private var pending: [Reply]
  private var recorded: [URLRequest] = []

  public init(replies: [Reply] = []) {
    self.pending = replies
  }

  /// Appends a reply to the end of the script.
  public func enqueue(_ reply: Reply) {
    pending.append(reply)
  }

  /// Every request the executor sent, in order.
  public var requests: [URLRequest] { recorded }

  /// The raw JSON bodies of every request, in order.
  public var requestBodies: [Data] { recorded.map { $0.httpBody ?? Data() } }

  /// Replies that have not been served yet.
  public var remainingReplyCount: Int { pending.count }

  /// The JSON object sent as the body of request `index`.
  ///
  /// The dictionary is built from the recorded bytes on each call.
  public func requestJSON(at index: Int) throws -> [String: any Sendable] {
    let body = recorded[index].httpBody ?? Data()
    let object = try JSONSerialization.jsonObject(with: body)
    guard let dictionary = object as? [String: Any] else {
      throw CocoaError(.propertyListReadCorrupt)
    }
    return Self.sendable(dictionary)
  }

  // MARK: OpenRouterHTTPTransport

  public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
    let reply = try next(for: request)
    return (reply.body, Self.response(for: request, reply: reply))
  }

  public func bytes(
    for request: URLRequest
  ) async throws -> (AsyncThrowingStream<UInt8, Error>, URLResponse) {
    let reply = try next(for: request)
    let body = reply.body
    let stream = AsyncThrowingStream<UInt8, Error> { continuation in
      for byte in body {
        continuation.yield(byte)
      }
      continuation.finish()
    }
    return (stream, Self.response(for: request, reply: reply))
  }

  // MARK: Private

  private func next(for request: URLRequest) throws -> Reply {
    recorded.append(request)
    guard !pending.isEmpty else {
      throw RepliesExhausted(requestCount: recorded.count)
    }
    return pending.removeFirst()
  }

  private static func response(for request: URLRequest, reply: Reply) -> URLResponse {
    HTTPURLResponse(
      url: request.url ?? URL(string: "https://openrouter.ai/api/v1")!,
      statusCode: reply.statusCode,
      httpVersion: "HTTP/1.1",
      headerFields: reply.headers
    )!
  }

  /// `JSONSerialization` yields Foundation containers; rebuild them from
  /// Sendable Swift values so the dictionary can leave the actor.
  private static func sendable(_ dictionary: [String: Any]) -> [String: any Sendable] {
    var out: [String: any Sendable] = [:]
    for (key, value) in dictionary {
      out[key] = sendable(value)
    }
    return out
  }

  private static func sendable(_ value: Any) -> any Sendable {
    switch value {
    case let dictionary as [String: Any]:
      return sendable(dictionary)
    case let array as [Any]:
      return array.map { sendable($0) }
    case let string as String:
      return string
    case let number as NSNumber:
      switch String(cString: number.objCType) {
      case "c", "B": return number.boolValue
      case "d", "f": return number.doubleValue
      default: return number.intValue
      }
    default:
      // NSNull
      return Optional<String>.none as any Sendable
    }
  }
}
