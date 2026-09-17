import Foundation
import FoundationModels
import Testing

@testable import OpenRouterAPI
@testable import OpenRouterForFoundationModels

private enum UseDeepModelKey: SessionPropertyKey {
  static var defaultValue: Bool { false }
}

private extension SessionPropertyValues {
  var useDeepFixtureModel: Bool {
    get { self[UseDeepModelKey.self] }
    set { self[UseDeepModelKey.self] = newValue }
  }
}

/// These tests keep the Foundation Models session boundary in the loop while
/// routing the executor's HTTP work through a finite, actor-isolated fixture.
/// The forwarding types are deliberately test-only: production continues to
/// expose `OpenRouterLanguageModel` with its normal `OpenRouterExecutor`.
@Suite
struct SessionCompatibilityTests {
  // MARK: - Test-only session forwarding

  private actor FixtureTransport: HTTPTransport {
    struct Reply: Sendable {
      let body: Data
      let statusCode: Int
    }

    private var replies: [Reply]
    private var requestBodies: [Data] = []

    init(replies: [Reply]) {
      self.replies = replies
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
      let reply = try nextReply(for: request)
      return (reply.body, response(for: request, statusCode: reply.statusCode))
    }

    func bytes(
      for request: URLRequest
    ) async throws -> (AsyncThrowingStream<UInt8, Error>, URLResponse) {
      let reply = try nextReply(for: request)
      let stream = AsyncThrowingStream<UInt8, Error> { continuation in
        for byte in reply.body {
          continuation.yield(byte)
        }
        continuation.finish()
      }
      return (stream, response(for: request, statusCode: reply.statusCode))
    }

    func recordedRequestBodies() -> [Data] {
      requestBodies
    }

    private func nextReply(for request: URLRequest) throws -> Reply {
      guard !replies.isEmpty else {
        throw FixtureError.repliesExhausted
      }
      requestBodies.append(request.httpBody ?? Data())
      return replies.removeFirst()
    }

    private func response(for request: URLRequest, statusCode: Int) -> URLResponse {
      HTTPURLResponse(
        url: request.url ?? URL(string: "https://fixture.invalid")!,
        statusCode: statusCode,
        httpVersion: nil,
        headerFields: nil
      )!
    }
  }

  private enum FixtureError: Error, Sendable {
    case repliesExhausted
  }

  /// `LanguageModelExecutor.Configuration` is Hashable, while an actor
  /// transport is intentionally identity-based. The wrapper makes that
  /// identity explicit and keeps the actor out of any global mutable state.
  private final class FixtureTransportBox: Sendable, Hashable {
    let value: FixtureTransport

    init(_ value: FixtureTransport) {
      self.value = value
    }

    static func == (lhs: FixtureTransportBox, rhs: FixtureTransportBox) -> Bool {
      lhs === rhs
    }

    func hash(into hasher: inout Hasher) {
      hasher.combine(ObjectIdentifier(self))
    }
  }

  private struct ForwardingModel: LanguageModel {
    typealias Executor = ForwardingExecutor

    let underlying: OpenRouterLanguageModel
    let transport: FixtureTransportBox

    var capabilities: LanguageModelCapabilities {
      underlying.capabilities
    }

    var executorConfiguration: ForwardingExecutor.Configuration {
      .init(
        underlying: underlying.executorConfiguration,
        transport: transport
      )
    }
  }

  private struct ForwardingExecutor: LanguageModelExecutor {
    typealias Model = ForwardingModel

    struct Configuration: Hashable, Sendable {
      let underlying: OpenRouterExecutor.Configuration
      let transport: FixtureTransportBox
    }

    private let executor: OpenRouterExecutor

    init(configuration: Configuration) throws {
      executor = OpenRouterExecutor(
        configuration: configuration.underlying,
        transport: configuration.transport.value
      )
    }

    func prewarm(model: ForwardingModel, transcript: Transcript) {
      executor.prewarm(model: model.underlying, transcript: transcript)
    }

    func respond(
      to request: LanguageModelExecutorGenerationRequest,
      model: ForwardingModel,
      streamingInto channel: LanguageModelExecutorGenerationChannel
    ) async throws {
      try await executor.respond(
        to: request,
        model: model.underlying,
        streamingInto: channel
      )
    }
  }

  @Generable
  struct SessionFixtureAnswer: Equatable, Sendable {
    let answer: String
    let count: Int
  }

  // MARK: - Dynamic profile fixture

  private struct FixtureProfiles: LanguageModelSession.DynamicProfile {
    let standard: ForwardingModel
    let deep: ForwardingModel

    @SessionProperty(\.useDeepFixtureModel) var useDeepModel

    var body: some LanguageModelSession.DynamicProfile {
      if useDeepModel {
        LanguageModelSession.Profile {
          Instructions("Use the deep fixture profile.")
        }
        .model(deep)
        .reasoningLevel(.deep)
      } else {
        LanguageModelSession.Profile {
          Instructions("Use the standard fixture profile.")
        }
        .model(standard)
      }
    }
  }

  // MARK: - Tests

  @Test func sessionRespondsThroughForwardingExecutor() async throws {
    let transport = FixtureTransport(replies: [
      .init(body: try sseResponse(contents: ["ordinary fixture response"]), statusCode: 200)
    ])
    let model = makeModel(id: "fixture/ordinary", transport: transport)
    let session = LanguageModelSession(model: model)

    let response = try await session.respond(to: "Say hello.")

    #expect(response.content == "ordinary fixture response")
    let bodies = await transport.recordedRequestBodies()
    #expect(bodies.count == 1)
    if let body = bodies.first {
      #expect(try requestObject(body)["model"] as? String == "fixture/ordinary")
      #expect(bodyString(body).contains("Say hello."))
    }
  }

  @Test func sessionStreamsContentThroughForwardingExecutor() async throws {
    let transport = FixtureTransport(replies: [
      .init(
        body: try sseResponse(contents: ["stream ", "fixture content"]),
        statusCode: 200
      )
    ])
    let model = makeModel(id: "fixture/stream", transport: transport)
    let session = LanguageModelSession(model: model)

    var snapshots: [String] = []
    for try await snapshot in session.streamResponse(to: "Stream a greeting.") {
      snapshots.append(snapshot.content)
    }

    #expect(snapshots.last == "stream fixture content")
    #expect(snapshots.contains("stream fixture content"))
    #expect((await transport.recordedRequestBodies()).count == 1)
  }

  @Test func sessionDecodesGenerableOutputThroughForwardingExecutor() async throws {
    let transport = FixtureTransport(replies: [
      .init(
        body: try sseResponse(contents: [#"{"answer":"structured fixture","count":7}"#]),
        statusCode: 200
      )
    ])
    let model = makeModel(
      id: "fixture/structured",
      transport: transport,
      guidedGeneration: true
    )
    let session = LanguageModelSession(model: model)

    let response = try await session.respond(
      to: "Return the fixture answer.",
      generating: SessionFixtureAnswer.self
    )

    #expect(response.content.answer == "structured fixture")
    #expect(response.content.count == 7)
    let bodies = await transport.recordedRequestBodies()
    #expect(bodies.count == 1)
    if let body = bodies.first {
      #expect(bodyString(body).contains("response_format"))
      #expect(bodyString(body).contains("structured fixture") == false)
    }
  }

  @Test func dynamicProfileSwitchKeepsTranscriptAcrossTurns() async throws {
    let transport = FixtureTransport(replies: [
      .init(body: try sseResponse(contents: ["first fixture response"]), statusCode: 200),
      .init(body: try sseResponse(contents: ["second fixture response"]), statusCode: 200),
    ])
    let box = FixtureTransportBox(transport)
    let standard = makeModel(id: "fixture/standard", transport: box, reasoning: true)
    let deep = makeModel(id: "fixture/deep", transport: box, reasoning: true)
    let session = LanguageModelSession(
      profile: FixtureProfiles(standard: standard, deep: deep)
    )

    let first = try await session.respond(to: "Remember the first fixture response.")
    #expect(first.content == "first fixture response")

    session.properties.useDeepFixtureModel = true
    let second = try await session.respond(to: "What did you remember from the first turn?")
    #expect(second.content == "second fixture response")

    let bodies = await transport.recordedRequestBodies()
    #expect(bodies.count == 2)
    if bodies.count == 2 {
      let firstBody = try requestObject(bodies[0])
      let secondBody = try requestObject(bodies[1])
      #expect(firstBody["model"] as? String == "fixture/standard")
      #expect(secondBody["model"] as? String == "fixture/deep")
      let messages = try #require(secondBody["messages"] as? [[String: Any]])
      #expect(messages.contains { $0["role"] as? String == "user" && $0["content"] as? String == "Remember the first fixture response." })
      #expect(messages.contains { $0["role"] as? String == "assistant" && $0["content"] as? String == "first fixture response" })
      #expect((secondBody["reasoning"] as? [String: Any])?["effort"] as? String == "high")
    }
  }

  @Generable
  struct EchoArguments {
    var value: String
  }

  private struct EchoTool: Tool {
    let name = "fixture_echo"
    let description = "Returns the supplied fixture value."
    func call(arguments: EchoArguments) async throws -> String { arguments.value }
  }

  @Test func toolContinuationReplaysOpaqueReasoningWithoutDuplicatingText() async throws {
    let details = [
      #"{"type":"reasoning.text","text":"checking","signature":"signed-opaque","format":"anthropic-claude-v1","index":0}"#,
      #"{"type":"reasoning.encrypted","data":"encrypted-opaque","id":"rs_1","format":"openai-responses-v1","index":1}"#,
    ]
    let arguments = try jsonString(#"{"value":"fixture tool result"}"#)
    let first = """
      data: {"id":"reasoning-tool","model":"fixture/tools","choices":[{"delta":{"reasoning":"checking","reasoning_details":[\(details[0])]}}]}

      data: {"choices":[{"delta":{"reasoning_details":[\(details[1])]}}]}

      data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_fixture","type":"function","function":{"name":"fixture_echo","arguments":\(arguments)}}]},"finish_reason":"tool_calls"}]}

      data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":2,"completion_tokens":3,"total_tokens":5}}

      data: [DONE]

      """
    let transport = FixtureTransport(replies: [
      .init(body: Data(first.utf8), statusCode: 200),
      .init(body: try sseResponse(contents: ["tool completed"]), statusCode: 200),
    ])
    let session = LanguageModelSession(
      model: makeModel(id: "fixture/tools", transport: transport, reasoning: true),
      tools: [EchoTool()]
    )
    let result = try await session.respond(to: "Use the fixture tool.")
    #expect(result.content == "tool completed")
    let bodies = await transport.recordedRequestBodies()
    #expect(bodies.count == 2)
    let body = try #require(bodies.last)
    let messages = try #require(requestObject(body)["messages"] as? [[String: Any]])
    let assistant = try #require(messages.first { $0["role"] as? String == "assistant" })
    #expect(assistant["reasoning"] as? String == "checking")
    let replayed = try #require(assistant["reasoning_details"] as? [[String: Any]])
    let actual = try JSONDecoder().decode([JSONValue].self, from: JSONSerialization.data(withJSONObject: replayed))
    #expect(actual == details.compactMap(JSONValue.parsed))
    #expect((assistant["tool_calls"] as? [[String: Any]])?.first?["id"] as? String == "call_fixture")
    #expect(messages.contains { $0["role"] as? String == "tool" && $0["content"] as? String == "fixture tool result" })
  }

  @Test func encryptedOnlyReasoningSurvivesTheNextUserTurn() async throws {
    let first = """
      data: {"choices":[{"delta":{"reasoning_details":[{"type":"reasoning.encrypted","data":"opaque-only","id":"rs_only"}]}}]}

      data: {"choices":[{"delta":{"content":"first answer"},"finish_reason":"stop"}]}

      data: [DONE]

      """
    let transport = FixtureTransport(replies: [
      .init(body: Data(first.utf8), statusCode: 200),
      .init(body: try sseResponse(contents: ["second answer"]), statusCode: 200),
    ])
    let session = LanguageModelSession(model: makeModel(id: "fixture/encrypted", transport: transport, reasoning: true))
    _ = try await session.respond(to: "First turn")
    _ = try await session.respond(to: "Second turn")
    let bodies = await transport.recordedRequestBodies()
    let lastBody = try #require(bodies.last)
    let messages = try #require(requestObject(lastBody)["messages"] as? [[String: Any]])
    let assistants = messages.filter { $0["role"] as? String == "assistant" }
    #expect(assistants.count == 1)
    let assistant = try #require(assistants.first)
    #expect(assistant["content"] as? String == "first answer")
    #expect((assistant["reasoning_details"] as? [[String: Any]])?.first?["data"] as? String == "opaque-only")
  }

  @Test func http200StreamFailureReachesSessionCaller() async throws {
    let body = """
      data: {"choices":[{"delta":{"content":"partial"}}]}

      data: {"error":{"code":"server_error","message":"Fixture provider disconnected"},"choices":[{"delta":{},"finish_reason":"error"}]}

      data: [DONE]

      """
    let transport = FixtureTransport(replies: [.init(body: Data(body.utf8), statusCode: 200)])
    let session = LanguageModelSession(model: makeModel(id: "fixture/error", transport: transport))
    do {
      _ = try await session.respond(to: "Fail the stream")
      Issue.record("HTTP 200 streaming error was treated as success")
    } catch let error as OpenRouterError {
      #expect(error == .upstream(message: "Fixture provider disconnected"))
    }
  }

  // MARK: - Fixture helpers

  private func makeModel(
    id: String,
    transport: FixtureTransport,
    guidedGeneration: Bool = false,
    reasoning: Bool = false
  ) -> ForwardingModel {
    makeModel(
      id: id,
      transport: FixtureTransportBox(transport),
      guidedGeneration: guidedGeneration,
      reasoning: reasoning
    )
  }

  private func makeModel(
    id: String,
    transport: FixtureTransportBox,
    guidedGeneration: Bool = false,
    reasoning: Bool = false
  ) -> ForwardingModel {
    let model = OpenRouterModel(
      id: id,
      capabilities: .init(
        toolCalling: true,
        guidedGeneration: guidedGeneration,
        reasoning: reasoning
      ),
      reasoning: reasoning
        ? .init(supportedEfforts: [.high, .medium, .low])
        : nil,
      isCatalogBacked: true
    )
    let underlying = OpenRouterLanguageModel(
      name: model,
      auth: .apiKey("fixture")
    )
    return ForwardingModel(underlying: underlying, transport: transport)
  }

  private func requestObject(_ data: Data) throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
  }

  private func bodyString(_ data: Data) -> String {
    String(decoding: data, as: UTF8.self)
  }

  private func sseResponse(contents: [String], model: String = "fixture/model") throws -> Data {
    let modelJSON = try jsonString(model)
    var frames: [String] = []
    frames.reserveCapacity(contents.count + 2)

    for content in contents {
      let contentJSON = try jsonString(content)
      frames.append(
        "data: {\"id\":\"fixture-response\",\"model\":\(modelJSON),\"choices\":[{\"delta\":{\"content\":\(contentJSON)}}]}\n\n"
      )
    }
    frames.append(
      "data: {\"id\":\"fixture-response\",\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":2,\"completion_tokens\":3,\"total_tokens\":5}}\n\n"
    )
    frames.append("data: [DONE]\n\n")
    return Data(frames.joined().utf8)
  }

  private func jsonString(_ value: String) throws -> String {
    let data = try JSONEncoder().encode(value)
    guard let string = String(data: data, encoding: .utf8) else {
      throw FixtureError.repliesExhausted
    }
    return string
  }
}
