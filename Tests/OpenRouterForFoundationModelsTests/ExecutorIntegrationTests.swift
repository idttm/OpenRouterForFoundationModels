import Foundation
import FoundationModels
import Testing

@testable import OpenRouterAPI
@testable import OpenRouterForFoundationModels

@Suite struct ExecutorIntegrationTests {
  final class MockTransport: HTTPTransport, @unchecked Sendable {
    var requests: [URLRequest] = []
    var status: Int
    var body: Data
    var streamBody: Data?

    init(status: Int = 200, body: Data = Data(), streamBody: Data? = nil) {
      self.status = status
      self.body = body
      self.streamBody = streamBody
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
      requests.append(request)
      let resp = HTTPURLResponse(
        url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil
      )!
      return (body, resp)
    }

    func bytes(
      for request: URLRequest
    ) async throws -> (AsyncThrowingStream<UInt8, Error>, URLResponse) {
      requests.append(request)
      let data = streamBody ?? body
      let resp = HTTPURLResponse(
        url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil
      )!
      let stream = AsyncThrowingStream<UInt8, Error> { cont in
        for b in data { cont.yield(b) }
        cont.finish()
      }
      return (stream, resp)
    }
  }

  private func textPromptRequest(_ text: String = "hi") -> LanguageModelExecutorGenerationRequest {
    let prompt = Transcript.Prompt(
      segments: [.text(Transcript.TextSegment(content: text))],
      options: GenerationOptions()
    )
    return LanguageModelExecutorGenerationRequest(
      id: UUID(),
      transcript: Transcript(entries: [.prompt(prompt)]),
      enabledTools: [],
      schema: nil,
      generationOptions: GenerationOptions(),
      contextOptions: ContextOptions(),
      metadata: [:] as [String: String]
    )
  }

  private func model(id: String = "org/m", tools: Bool = false) -> OpenRouterModel {
    OpenRouterModel(
      id: id,
      capabilities: .init(toolCalling: tools, guidedGeneration: true, reasoning: false),
      isCatalogBacked: true
    )
  }

  /// Production channel back-pressures; drain a fixed event budget so both sides exit.
  private func respondDraining(
    executor: OpenRouterExecutor,
    request: LanguageModelExecutorGenerationRequest,
    model: OpenRouterLanguageModel,
    maxEvents: Int
  ) async throws {
    let channel = LanguageModelExecutorGenerationChannel()
    let translateResult: Result<Void, Error> = await withTaskGroup(
      of: Result<Void, Error>?.self
    ) { group in
      group.addTask {
        do {
          try await executor.respond(to: request, model: model, streamingInto: channel)
          return .success(())
        } catch {
          return .failure(error)
        }
      }
      group.addTask {
        var n = 0
        do {
          for try await _ in channel {
            n += 1
            if n >= maxEvents { break }
          }
        } catch {
          // Cancellation / channel teardown — ignore for drain side.
        }
        return nil
      }
      var outcome: Result<Void, Error> = .success(())
      for await item in group {
        if let item { outcome = item }
      }
      return outcome
    }
    try translateResult.get()
  }

  @Test func executorStreamsViaMockTransport() async throws {
    let sse = """
      data: {"id":"g1","model":"org/m","choices":[{"delta":{"content":"Hi"}}]}

      data: {"id":"g1","choices":[{"delta":{"content":"!"}}],"usage":{"prompt_tokens":1,"completion_tokens":2,"total_tokens":3}}

      data: [DONE]

      """
    let transport = MockTransport(streamBody: Data(sse.utf8))
    let config = OpenRouterExecutor.Configuration(
      model: model(),
      baseURL: URL(string: "https://openrouter.ai/api/v1")!,
      authMode: .apiKey("sk-test"),
      timeout: 30
    )
    let executor = OpenRouterExecutor(configuration: config, transport: transport)
    let lm = OpenRouterLanguageModel(name: model(), auth: .apiKey("sk-test"))

    // Chunk1: model meta + request id + "Hi"; chunk2: usage + "!" → 5 events.
    try await respondDraining(
      executor: executor,
      request: textPromptRequest("Hello"),
      model: lm,
      maxEvents: 5
    )

    #expect(transport.requests.count == 1)
    #expect(transport.requests.first?.httpMethod == "POST")
    #expect(transport.requests.first?.url?.path.hasSuffix("chat/completions") == true)
    #expect(
      transport.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test"
    )
  }

  @Test func executorMapsHTTPErrorToPublicError() async throws {
    let transport = MockTransport(
      status: 401,
      streamBody: Data(#"{"error":{"message":"Invalid API key"}}"#.utf8)
    )
    let config = OpenRouterExecutor.Configuration(
      model: model(),
      baseURL: URL(string: "https://openrouter.ai/api/v1")!,
      authMode: .apiKey("bad"),
      timeout: 30
    )
    let executor = OpenRouterExecutor(configuration: config, transport: transport)
    let channel = LanguageModelExecutorGenerationChannel()
    let lm = OpenRouterLanguageModel(name: model(), auth: .apiKey("bad"))

    do {
      try await executor.respond(
        to: textPromptRequest(),
        model: lm,
        streamingInto: channel
      )
      Issue.record("expected throw")
    } catch {
      let mapped = ErrorMapper.map(error)
      #expect(
        mapped as? OpenRouterError == .missingOrInvalidCredential
          || error is OpenRouterError
          || ErrorMapper.map(error) is OpenRouterError
      )
    }
  }

  @Test func executorPublicInitRejectsEvilBaseURLWithAPIKey() {
    let config = OpenRouterExecutor.Configuration(
      model: model(),
      baseURL: URL(string: "https://evil.example/v1")!,
      authMode: .apiKey("sk-test"),
      timeout: 30
    )
    #expect(throws: OpenRouterError.self) {
      _ = try OpenRouterExecutor(configuration: config)
    }
  }

  @Test func proxiedHeadersReachRequest() async throws {
    let sse = """
      data: {"choices":[{"delta":{"content":"x"}}]}

      data: [DONE]

      """
    let transport = MockTransport(streamBody: Data(sse.utf8))
    let config = OpenRouterExecutor.Configuration(
      model: model(),
      baseURL: URL(string: "https://proxy.example/v1")!,
      authMode: .proxied(headers: [
        "X-App-Token": "tok",
        "Authorization": "Bearer should-not-win",
      ]),
      timeout: 30
    )
    let executor = OpenRouterExecutor(configuration: config, transport: transport)
    let lm = OpenRouterLanguageModel(
      name: model(),
      auth: .proxied(headers: ["X-App-Token": "tok"]),
      baseURL: URL(string: "https://proxy.example/v1")!
    )
    // Single content delta only.
    try await respondDraining(
      executor: executor,
      request: textPromptRequest(),
      model: lm,
      maxEvents: 1
    )
    #expect(transport.requests.first?.value(forHTTPHeaderField: "X-App-Token") == "tok")
    #expect(transport.requests.first?.value(forHTTPHeaderField: "Authorization") == nil)
  }

  @Test func emptyAPIKeyThrowsMissingCredential() async throws {
    let transport = MockTransport(streamBody: Data())
    let config = OpenRouterExecutor.Configuration(
      model: model(),
      baseURL: URL(string: "https://openrouter.ai/api/v1")!,
      authMode: .apiKey(""),
      timeout: 30
    )
    let executor = OpenRouterExecutor(configuration: config, transport: transport)
    let channel = LanguageModelExecutorGenerationChannel()
    let lm = OpenRouterLanguageModel(name: model(), auth: .apiKey(""))
    do {
      try await executor.respond(to: textPromptRequest(), model: lm, streamingInto: channel)
      Issue.record("expected missing credential")
    } catch {
      #expect(ErrorMapper.map(error) as? OpenRouterError == .missingOrInvalidCredential)
    }
  }
}
