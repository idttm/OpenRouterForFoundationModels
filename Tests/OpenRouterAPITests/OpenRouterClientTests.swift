import Foundation
import Testing

@testable import OpenRouterAPI

@Suite struct OpenRouterClientTests {
  @Test func listModelsDecodesViaMockTransport() async throws {
    let body: Data
    if let url = Bundle.module.url(
      forResource: "models_sample",
      withExtension: "json",
      subdirectory: "Fixtures"
    ) ?? Bundle.module.url(forResource: "models_sample", withExtension: "json") {
      body = try Data(contentsOf: url)
    } else {
      let path = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/models_sample.json")
      body = try Data(contentsOf: path)
    }

    let transport = MockTransport(status: 200, body: body)
    let client = OpenRouterClient(
      configuration: .init(auth: .apiKey("sk-test")),
      transport: transport
    )
    let models = try await client.listModels()
    #expect(models.count == 3)
    #expect(models.contains { $0.id == "tencent/hy3:free" })
    #expect(transport.requests.count == 1)
    #expect(transport.requests.first?.url?.path.hasSuffix("/models") == true)
    #expect(transport.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test")
  }

  @Test func streamYieldsChunksFromSSEBody() async throws {
    let sse = """
      data: {"id":"g1","choices":[{"delta":{"content":"A"}}]}

      data: {"id":"g1","choices":[{"delta":{"content":"B"}}],"usage":{"prompt_tokens":1,"completion_tokens":2,"total_tokens":3}}

      data: [DONE]

      """
    let transport = MockTransport(status: 200, body: Data(sse.utf8))
    let client = OpenRouterClient(
      configuration: .init(auth: .apiKey("sk-test")),
      transport: transport
    )
    var texts: [String] = []
    for try await chunk in client.stream(
      ChatCompletionRequest(model: "x", messages: [.user("hi")], stream: true)
    ) {
      if let c = chunk.choices.first?.delta?.content { texts.append(c) }
    }
    #expect(texts == ["A", "B"])
    #expect(transport.requests.first?.httpMethod == "POST")
  }

  @Test func mapsHTTPErrorToAPIError() async throws {
    let body = Data(#"{"error":{"message":"Invalid API key"}}"#.utf8)
    let transport = MockTransport(status: 401, body: body)
    let client = OpenRouterClient(
      configuration: .init(auth: .apiKey("bad")),
      transport: transport
    )
    do {
      _ = try await client.listModels()
      Issue.record("expected throw")
    } catch let error as APIError {
      #expect(error.kind == .authentication)
    }
  }

  @Test func listModelsMergesCallerHeadersForProxiedAuth() async throws {
    let transport = MockTransport(status: 200, body: Data(#"{"data":[]}"#.utf8))
    let client = OpenRouterClient(
      configuration: .init(auth: .proxied(headers: [:])),
      transport: transport
    )
    _ = try await client.listModels(headers: ["X-App-Token": "relay-token"])
    #expect(transport.requests.count == 1)
    #expect(transport.requests.first?.value(forHTTPHeaderField: "X-App-Token") == "relay-token")
    #expect(transport.requests.first?.value(forHTTPHeaderField: "Authorization") == nil)
  }
}


// MARK: - Mock

final class MockTransport: HTTPTransport, @unchecked Sendable {
  struct Canned {
    var status: Int
    var body: Data
  }

  private let responses: [Canned]
  private var index = 0
  private(set) var requests: [URLRequest] = []

  init(status: Int, body: Data) {
    self.responses = [Canned(status: status, body: body)]
  }

  func data(for request: URLRequest) async throws -> (Data, URLResponse) {
    requests.append(request)
    let canned = next()
    return (canned.body, http(request, status: canned.status))
  }

  func bytes(
    for request: URLRequest
  ) async throws -> (AsyncThrowingStream<UInt8, Error>, URLResponse) {
    requests.append(request)
    let canned = next()
    let stream = AsyncThrowingStream<UInt8, Error> { cont in
      for b in canned.body { cont.yield(b) }
      cont.finish()
    }
    return (stream, http(request, status: canned.status))
  }

  private func next() -> Canned {
    let i = min(index, responses.count - 1)
    index += 1
    return responses[i]
  }

  private func http(_ request: URLRequest, status: Int) -> HTTPURLResponse {
    HTTPURLResponse(
      url: request.url!,
      statusCode: status,
      httpVersion: "HTTP/1.1",
      headerFields: nil
    )!
  }
}
