import Foundation

/// Thin HTTP client for OpenRouter Chat Completions + Models.
package struct OpenRouterClient: Sendable {
  package let configuration: Configuration
  private let transport: any HTTPTransport

  private static let jsonEncoder: JSONEncoder = {
    let e = JSONEncoder()
    // Stable keys for tests / caching; cost is small vs network.
    e.outputFormatting = [.sortedKeys]
    return e
  }()

  private static let jsonDecoder = JSONDecoder()

  package init(configuration: Configuration, session: URLSession = .shared) {
    self.init(configuration: configuration, transport: URLSessionTransport(session: session))
  }

  package init(configuration: Configuration, transport: any HTTPTransport) {
    self.configuration = configuration
    self.transport = transport
  }

  // MARK: - Models catalog

  package func listModels(headers: [String: String] = [:]) async throws -> [ModelDescriptor] {
    var req = URLRequest(url: configuration.baseURL.appending(path: "models"))
    req.httpMethod = "GET"
    applyHeaders(to: &req, extra: headers)

    let (data, response) = try await transport.data(for: req)
    try Self.check(response, body: data)
    let decoded = try Self.jsonDecoder.decode(ModelsListResponse.self, from: data)
    return decoded.data
  }

  // MARK: - Non-streaming

  package func send(
    _ request: ChatCompletionRequest,
    headers: [String: String] = [:]
  ) async throws -> ChatCompletionResponse {
    var body = request
    body.stream = false
    let (data, response) = try await transport.data(for: urlRequest(for: body, headers: headers))
    try Self.check(response, body: data)
    return try Self.jsonDecoder.decode(ChatCompletionResponse.self, from: data)
  }

  // MARK: - Streaming

  package func stream(
    _ request: ChatCompletionRequest,
    headers: [String: String] = [:]
  ) -> AsyncThrowingStream<StreamChunk, Error> {
    AsyncThrowingStream { continuation in
      let task = Task {
        do {
          var body = request
          body.stream = true
          let (bytes, response) = try await transport.bytes(
            for: urlRequest(for: body, headers: headers)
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

  // MARK: - Request building

  private func urlRequest(
    for body: ChatCompletionRequest,
    headers: [String: String]
  ) throws -> URLRequest {
    var req = URLRequest(url: configuration.baseURL.appending(path: "chat/completions"))
    req.httpMethod = "POST"
    applyHeaders(to: &req, extra: headers)
    req.httpBody = try Self.jsonEncoder.encode(body)
    return req
  }

  /// Apply defaults, then sanitized extras, then re-apply protected defaults so
  /// caller headers cannot clobber Authorization / Content-Type / User-Agent.
  private func applyHeaders(to req: inout URLRequest, extra: [String: String]) {
    applyDefaultHeaders(to: &req)
    for (key, value) in Self.sanitizeExtraHeaders(extra) {
      req.setValue(value, forHTTPHeaderField: key)
    }
    applyDefaultHeaders(to: &req)
  }

  private func applyDefaultHeaders(to req: inout URLRequest) {
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue(Telemetry.userAgent, forHTTPHeaderField: "User-Agent")
    switch configuration.auth {
    case .apiKey(let key):
      req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    case .none:
      break
    }
    if let referer = configuration.httpReferer {
      req.setValue(referer, forHTTPHeaderField: "HTTP-Referer")
    }
    if let title = configuration.appTitle {
      req.setValue(title, forHTTPHeaderField: "X-OpenRouter-Title")
    }
  }

  /// Strip CR/LF and block hop-by-hop / auth override headers.
  private static func sanitizeExtraHeaders(_ headers: [String: String]) -> [String: String] {
    HeaderSanitizer.sanitize(headers)
  }

  package static func check(_ response: URLResponse, body: Data) throws {
    guard let http = response as? HTTPURLResponse else { return }
    guard http.statusCode >= 400 else { return }
    var error = APIError(statusCode: http.statusCode, body: body)
    error.applyRetryHeaders(from: http)
    throw error
  }
}

enum Telemetry {
  static let userAgent = "OpenRouterForFoundationModels/0.1.2 (Swift)"
}
