import Foundation

/// A small client for OpenRouter's Chat Completions and Models endpoints, with
/// no Foundation Models dependency.
///
/// Use it for a request that is not a `LanguageModelSession` turn: function
/// tools whose calls the host runs, a short tool-less completion, a request
/// with OpenRouter's server-side web search.
/// ``send(_:headers:deadline:)`` returns the decoded response.
///
/// When the request must outlive the app's process (a background
/// `URLSession` upload), build it with ``urlRequest(for:streaming:headers:)``
/// and decode the reply later with ``decodeResponse(_:statusCode:headers:)``:
/// both behave exactly as ``send(_:headers:deadline:)`` does.
///
/// Request bodies are encoded with sorted keys, so equal requests are equal
/// bytes (a prompt-cache prefix depends on it).
///
/// Every request path checks the configuration first
/// (``Configuration/validate()``): an API key is sent only to OpenRouter's
/// own host over HTTPS, a relay only over HTTPS or to a loopback address. A
/// refused configuration throws ``OpenRouterEndpointError`` before a request
/// is built or the transport is called.
public struct OpenRouterClient: Sendable {
  public let configuration: Configuration
  private let transport: any OpenRouterHTTPTransport

  private static let jsonDecoder = JSONDecoder()

  /// A client on `URLSession`.
  public init(configuration: Configuration, session: URLSession = .shared) {
    self.init(configuration: configuration, transport: URLSessionTransport(session: session))
  }

  /// A client on your own transport (a scripted one in tests).
  public init(configuration: Configuration, transport: any OpenRouterHTTPTransport) {
    self.configuration = configuration
    self.transport = transport
  }

  // MARK: - Models catalog

  /// `GET {baseURL}/models`: OpenRouter's model list. Never retried.
  ///
  /// Each entry is read on its own: one without an `id` (or that is not an
  /// object) is skipped and the others are returned in order; a field of an
  /// unexpected type reads as `nil` (``OpenRouterModelDescriptor/raw`` keeps
  /// it).
  ///
  /// - Parameter headers: Extra headers; they cannot replace the ones the
  ///   package manages.
  /// - Throws: ``OpenRouterEndpointError`` for a refused configuration
  ///   (nothing sent), ``OpenRouterAPIError`` for an HTTP error.
  public func listModels(
    headers: [String: String] = [:]
  ) async throws -> [OpenRouterModelDescriptor] {
    try configuration.validate()
    var req = URLRequest(url: configuration.baseURL.appending(path: "models"))
    req.httpMethod = "GET"
    applyHeaders(to: &req, extra: headers)

    let (data, response) = try await transport.data(for: req)
    try Self.check(response, body: data)
    let decoded = try Self.jsonDecoder.decode(ModelsListResponse.self, from: data)
    return decoded.data
  }

  // MARK: - Non-streaming

  /// One non-streamed `POST {baseURL}/chat/completions`.
  ///
  /// With ``Configuration/retryPolicy`` set, a retryable failure (a 429, a
  /// 408, 502, 503 or 504, a retryable `error` object in a 200 body, a
  /// connection that could not be opened or was lost) is sent again under
  /// that policy's rule; by default the request is sent once.
  ///
  /// - Parameters:
  ///   - headers: Extra headers (a relay's own, for example). They cannot
  ///     replace `Authorization`, `Content-Type` or `User-Agent`, and control
  ///     characters are removed.
  ///   - deadline: When the whole call must end, retries and waits included:
  ///     no attempt starts and no wait runs past it, and each attempt's
  ///     `URLRequest.timeoutInterval` is cut to the time left. An attempt
  ///     still in flight at the deadline is cancelled and the call throws
  ///     `URLError(.timedOut)` at once (it does not wait for a transport that
  ///     ignores cancellation); a reply that arrives after the deadline is
  ///     refused with the same error. A failure that ends an attempt before
  ///     the deadline surfaces as is when no retry fits in the time left.
  /// - Throws: ``OpenRouterEndpointError`` for a refused configuration
  ///   (nothing sent); ``OpenRouterAPIError`` for an HTTP error or an `error`
  ///   object in a 200 body (top level or on a choice); a transport error as
  ///   is; a `DecodingError` for a body that is not a chat completion. With
  ///   retries on, the error carries the attempt count: read it with
  ///   ``attempts(of:)``.
  public func send(
    _ request: OpenRouterChatRequest,
    headers: [String: String] = [:],
    deadline: Date? = nil
  ) async throws -> OpenRouterChatResponse {
    try await sendWithHTTPDetails(request, headers: headers, deadline: deadline).body
  }

  /// ``send(_:headers:deadline:)``, also returning the HTTP status and
  /// response headers, which a host behind a relay may need. The headers are
  /// handed over untouched; the reply's description shows only their names.
  public func sendWithHTTPDetails(
    _ request: OpenRouterChatRequest,
    headers: [String: String] = [:],
    deadline: Date? = nil
  ) async throws -> OpenRouterHTTPReply<OpenRouterChatResponse> {
    let built = try urlRequest(for: request, streaming: false, headers: headers)
    let policy = configuration.retryPolicy
    guard policy.maxRetries > 0 || deadline != nil else {
      return try await attempt(built)
    }

    let environment = policy.environment ?? .live
    let counts = policy.maxRetries > 0
    var attempts = 0
    var waited: TimeInterval = 0
    while true {
      var attemptRequest = built
      if let deadline {
        let left = deadline.timeIntervalSince(environment.now())
        guard left > 0 else {
          throw Self.annotated(URLError(.timedOut), attempts: counts ? attempts : nil)
        }
        attemptRequest.timeoutInterval = min(built.timeoutInterval, left)
      }
      attempts += 1
      do {
        return try await attempt(attemptRequest, deadline: deadline, clock: environment)
      } catch {
        let now = environment.now()
        guard
          let wait = policy.delay(
            beforeRetry: attempts,
            after: error,
            waited: waited,
            now: now,
            random: environment.random()
          ),
          deadline.map({ now.addingTimeInterval(wait) < $0 }) ?? true
        else {
          throw Self.annotated(error, attempts: counts ? attempts : nil)
        }
        // Cancellation ends the wait with CancellationError, never a retry.
        try await environment.sleep(wait)
        waited += wait
      }
    }
  }

  /// One attempt bounded by `deadline` (see ``send(_:headers:deadline:)``).
  private func attempt(
    _ request: URLRequest,
    deadline: Date?,
    clock: RetryEnvironment
  ) async throws -> OpenRouterHTTPReply<OpenRouterChatResponse> {
    guard let deadline else { return try await attempt(request) }
    let left = deadline.timeIntervalSince(clock.now())
    guard left > 0 else { throw URLError(.timedOut) }
    let reply = try await DeadlineRace.run(seconds: left) { try await self.attempt(request) }
    // A reply that arrived late is refused like one still in flight.
    guard clock.now() < deadline else { throw URLError(.timedOut) }
    return reply
  }

  private func attempt(
    _ request: URLRequest
  ) async throws -> OpenRouterHTTPReply<OpenRouterChatResponse> {
    let (data, response) = try await transport.data(for: request)
    let http = response as? HTTPURLResponse
    return OpenRouterHTTPReply(
      body: try Self.decode(data, response: response),
      statusCode: http?.statusCode,
      headers: http.map(Self.headerFields) ?? [:]
    )
  }

  /// The `userInfo` key under which a `URLError` from a retried call carries
  /// its attempt count.
  public static let attemptsUserInfoKey = "OpenRouterClientAttempts"

  /// How many HTTP attempts a call made before it threw `error`, when
  /// retries were on (``Configuration/retryPolicy``): from
  /// ``OpenRouterAPIError/attempts``, or a `URLError`'s
  /// ``attemptsUserInfoKey``. `nil` for a call without retries and for other
  /// errors.
  public static func attempts(of error: any Error) -> Int? {
    switch error {
    case let api as OpenRouterAPIError:
      return api.attempts
    case let url as URLError:
      return url.userInfo[attemptsUserInfoKey] as? Int
    default:
      return nil
    }
  }

  private static func annotated(_ error: any Error, attempts: Int?) -> any Error {
    guard let attempts else { return error }
    switch error {
    case var api as OpenRouterAPIError:
      api.attempts = attempts
      return api
    case let url as URLError:
      var info = url.userInfo
      info[attemptsUserInfoKey] = attempts
      return URLError(url.code, userInfo: info)
    default:
      return error
    }
  }

  // MARK: - Streaming

  /// A streamed request (package level: the session path's). Checks the
  /// configuration like every other path.
  package func stream(
    _ request: OpenRouterChatRequest,
    headers: [String: String] = [:]
  ) -> AsyncThrowingStream<StreamChunk, Error> {
    AsyncThrowingStream { continuation in
      let task = Task {
        do {
          let (bytes, response) = try await transport.bytes(
            for: urlRequest(for: request, streaming: true, headers: headers)
          )
          if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            var errorBody = Data()
            errorBody.reserveCapacity(1024)
            for try await byte in bytes { errorBody.append(byte) }
            try Self.check(response, body: errorBody)
          }
          var anyChunk = false
          for try await chunk in SSEParser.chunks(from: bytes) {
            anyChunk = true
            continuation.yield(chunk)
          }
          // SSEParser already throws on empty decode; keep as belt-and-suspenders.
          if !anyChunk {
            throw APIError(
              kind: .api,
              message: "Stream ended without any decodable chat chunks.",
              statusCode: nil
            )
          }
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }

  // MARK: - Send it yourself

  /// The exact `URLRequest` ``send(_:headers:deadline:)`` would send for
  /// `request` (`streaming: false`): URL, method, the configured auth and
  /// attribution headers, `headers`, and the body bytes.
  /// ``OpenRouterChatRequest/stream`` is set from `streaming`.
  ///
  /// For a background `URLSession` upload, write `httpBody` to a file and
  /// upload it with this request; decode the reply with
  /// ``decodeResponse(_:statusCode:headers:)``. Use `streaming: false` there:
  /// a stream's body is a series of events, not one response.
  ///
  /// - Throws: ``OpenRouterEndpointError`` when the configuration may not be
  ///   sent to its base URL (see ``Configuration/validate()``).
  public func urlRequest(
    for request: OpenRouterChatRequest,
    streaming: Bool = false,
    headers: [String: String] = [:]
  ) throws -> URLRequest {
    try configuration.validate()
    var body = request
    body.stream = streaming
    var req = URLRequest(url: configuration.baseURL.appending(path: "chat/completions"))
    req.httpMethod = "POST"
    applyHeaders(to: &req, extra: headers)
    // Sorted keys, with schemas spliced in so their property order survives.
    req.httpBody = try RequestBodyEncoder.encode(body)
    return req
  }

  /// Decodes a non-streamed `POST /chat/completions` reply the host fetched
  /// itself, exactly as ``send(_:headers:deadline:)`` would: the response, or
  /// the same ``OpenRouterAPIError`` for an HTTP error (status, code,
  /// metadata, retry-after) or an `error` object in a 200 body, or a
  /// `DecodingError`.
  public static func decodeResponse(
    _ data: Data,
    from response: HTTPURLResponse
  ) throws -> OpenRouterChatResponse {
    try decode(data, response: response)
  }

  /// ``decodeResponse(_:from:)`` from a status and headers the host stored
  /// (header names are matched without regard to case).
  public static func decodeResponse(
    _ data: Data,
    statusCode: Int,
    headers: [String: String] = [:]
  ) throws -> OpenRouterChatResponse {
    // A placeholder URL: only the status and headers are read.
    guard
      let response = HTTPURLResponse(
        url: URL(string: "https://localhost/chat/completions")!,
        statusCode: statusCode,
        httpVersion: "HTTP/1.1",
        headerFields: headers
      )
    else {
      throw APIError(kind: .other, message: "Invalid HTTP status \(statusCode).")
    }
    return try decode(data, response: response)
  }

  private static func decode(_ data: Data, response: URLResponse) throws -> OpenRouterChatResponse {
    try check(response, body: data)
    let decoded = try jsonDecoder.decode(OpenRouterChatResponse.self, from: data)
    if var error = decoded.embeddedError {
      // A rate limit inside a 200 keeps the wait the response's headers ask
      // for, read by the same rule as an HTTP error's.
      if let http = response as? HTTPURLResponse { error.applyRetryHeaders(from: http) }
      throw error
    }
    return decoded
  }

  private static func headerFields(_ response: HTTPURLResponse) -> [String: String] {
    var fields: [String: String] = [:]
    for (key, value) in response.allHeaderFields {
      guard let name = key as? String else { continue }
      fields[name] = (value as? String) ?? "\(value)"
    }
    return fields
  }

  // MARK: - Headers

  /// Apply defaults, then sanitized extras, then re-apply protected defaults so
  /// caller headers cannot clobber Authorization / Content-Type / User-Agent.
  private func applyHeaders(to req: inout URLRequest, extra: [String: String]) {
    applyDefaultHeaders(to: &req)
    for (key, value) in HeaderSanitizer.sanitize(extra) {
      req.setValue(value, forHTTPHeaderField: key)
    }
    applyDefaultHeaders(to: &req)
  }

  private func applyDefaultHeaders(to req: inout URLRequest) {
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue(Telemetry.userAgent, forHTTPHeaderField: "User-Agent")
    switch configuration.auth {
    case .apiKey(let key):
      if !key.isEmpty {
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
      }
    case .proxied(let relayHeaders):
      for (key, value) in HeaderSanitizer.sanitize(relayHeaders) {
        req.setValue(value, forHTTPHeaderField: key)
      }
    }
    if let referer = configuration.appAttribution?.referer {
      req.setValue(referer, forHTTPHeaderField: "HTTP-Referer")
    }
    if let title = configuration.appAttribution?.title {
      req.setValue(title, forHTTPHeaderField: "X-OpenRouter-Title")
    }
  }

  /// Throws the classified error of an HTTP failure, with its retry headers.
  package static func check(_ response: URLResponse, body: Data) throws {
    guard let http = response as? HTTPURLResponse else { return }
    guard http.statusCode >= 400 else { return }
    var error = APIError(statusCode: http.statusCode, body: body)
    error.applyRetryHeaders(from: http)
    throw error
  }
}

package enum Telemetry {
  /// This package's version.
  package static let version = "0.4.0"
  static let userAgent = "OpenRouterForFoundationModels/\(version) (Swift)"
}
