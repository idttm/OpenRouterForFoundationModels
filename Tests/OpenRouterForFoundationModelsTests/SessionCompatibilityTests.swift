import Foundation
import FoundationModels
import Testing

@testable import OpenRouterAPI
@_spi(Testing) @testable import OpenRouterForFoundationModels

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
/// routing HTTP through the package's public transport hook: the framework
/// instantiates the production `OpenRouterExecutor` from the model's
/// `executorConfiguration`, which carries the scripted transport.
@Suite
struct SessionCompatibilityTests {
  @Generable
  struct SessionFixtureAnswer: Equatable, Sendable {
    let answer: String
    let count: Int
  }

  // MARK: - Dynamic profile fixture

  private struct FixtureProfiles: LanguageModelSession.DynamicProfile {
    let standard: OpenRouterLanguageModel
    let deep: OpenRouterLanguageModel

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

  @Test func sessionRespondsThroughTheProductionExecutor() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [
      SessionFixture.textReply(["ordinary fixture response"])
    ])
    let session = LanguageModelSession(
      model: SessionFixture.model(id: "fixture/ordinary", transport: transport)
    )

    let response = try await session.respond(to: "Say hello.")

    #expect(response.content == "ordinary fixture response")
    let requests = await transport.requests
    #expect(requests.count == 1)
    let request = try #require(requests.first)
    #expect(request.url?.absoluteString == "https://openrouter.ai/api/v1/chat/completions")
    #expect(request.httpMethod == "POST")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
    let body = try await transport.requestJSON(at: 0)
    #expect(body["model"] as? String == "fixture/ordinary")
    #expect(body["stream"] as? Bool == true)
    let messages = try SessionFixture.messages(request.httpBody ?? Data())
    #expect(messages.last?["role"] as? String == "user")
    #expect(messages.last?["content"] as? String == "Say hello.")
    #expect(await transport.remainingReplyCount == 0)
  }

  @Test func sessionStreamsContentThroughTheProductionExecutor() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [
      SessionFixture.textReply(["stream ", "fixture content"])
    ])
    let session = LanguageModelSession(
      model: SessionFixture.model(id: "fixture/stream", transport: transport)
    )

    var snapshots: [String] = []
    for try await snapshot in session.streamResponse(to: "Stream a greeting.") {
      snapshots.append(snapshot.content)
    }

    #expect(snapshots.last == "stream fixture content")
    #expect((await transport.requests).count == 1)
  }

  @Test func sessionDecodesGenerableOutputThroughTheProductionExecutor() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [
      SessionFixture.textReply([#"{"answer":"structured fixture","count":7}"#])
    ])
    let session = LanguageModelSession(
      model: SessionFixture.model(id: "fixture/structured", transport: transport, guidedGeneration: true)
    )

    let response = try await session.respond(
      to: "Return the fixture answer.",
      generating: SessionFixtureAnswer.self
    )

    #expect(response.content.answer == "structured fixture")
    #expect(response.content.count == 7)
    let body = try SessionFixture.object(try #require(await transport.requestBodies.first))
    let format = try #require(body["response_format"] as? [String: Any])
    #expect(format["type"] as? String == "json_schema")
    #expect((format["json_schema"] as? [String: Any])?["name"] as? String == "response")
  }

  @Test func dynamicProfileSwitchKeepsTranscriptAcrossTurns() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [
      SessionFixture.textReply(["first fixture response"]),
      SessionFixture.textReply(["second fixture response"]),
    ])
    let standard = SessionFixture.model(id: "fixture/standard", transport: transport, reasoning: true)
    let deep = SessionFixture.model(id: "fixture/deep", transport: transport, reasoning: true)
    let session = LanguageModelSession(
      profile: FixtureProfiles(standard: standard, deep: deep)
    )

    let first = try await session.respond(to: "Remember the first fixture response.")
    #expect(first.content == "first fixture response")

    session.properties.useDeepFixtureModel = true
    let second = try await session.respond(to: "What did you remember from the first turn?")
    #expect(second.content == "second fixture response")

    let bodies = await transport.requestBodies
    #expect(bodies.count == 2)
    if bodies.count == 2 {
      let firstBody = try SessionFixture.object(bodies[0])
      let secondBody = try SessionFixture.object(bodies[1])
      #expect(firstBody["model"] as? String == "fixture/standard")
      #expect(secondBody["model"] as? String == "fixture/deep")
      let messages = try SessionFixture.messages(bodies[1])
      #expect(messages.contains { $0["role"] as? String == "user" && $0["content"] as? String == "Remember the first fixture response." })
      #expect(messages.contains { $0["role"] as? String == "assistant" && $0["content"] as? String == "first fixture response" })
      #expect((secondBody["reasoning"] as? [String: Any])?["effort"] as? String == "high")
    }
  }

  @Test func toolContinuationReplaysOpaqueReasoningAndTheToolCallID() async throws {
    let details = [
      #"{"type":"reasoning.text","text":"checking","signature":"signed-opaque","format":"anthropic-claude-v1","index":0}"#,
      #"{"type":"reasoning.encrypted","data":"encrypted-opaque","id":"rs_1","format":"openai-responses-v1","index":1}"#,
    ]
    let arguments = SessionFixture.json(#"{"value":"fixture tool result"}"#)
    let transport = ScriptedOpenRouterTransport(replies: [
      .sse([
        #"{"id":"reasoning-tool","model":"fixture/tools","choices":[{"delta":{"reasoning":"checking","reasoning_details":[\#(details[0])]}}]}"#,
        #"{"choices":[{"delta":{"reasoning_details":[\#(details[1])]}}]}"#,
        #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_fixture","type":"function","function":{"name":"fixture_echo","arguments":\#(arguments)}}]},"finish_reason":"tool_calls"}]}"#,
        #"{"choices":[{"delta":{},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":2,"completion_tokens":3,"total_tokens":5}}"#,
      ]),
      SessionFixture.textReply(["tool completed"]),
    ])
    let session = LanguageModelSession(
      model: SessionFixture.model(id: "fixture/tools", transport: transport, reasoning: true),
      tools: [FixtureEchoTool()]
    )
    let result = try await session.respond(to: "Use the fixture tool.")
    #expect(result.content == "tool completed")

    // The framework hands the provider's call id back as ToolOutput.id.
    let output = session.transcript.compactMap { entry -> Transcript.ToolOutput? in
      if case .toolOutput(let output) = entry { return output }
      return nil
    }
    #expect(output.map(\.id) == ["call_fixture"])

    let bodies = await transport.requestBodies
    #expect(bodies.count == 2)
    let messages = try SessionFixture.messages(try #require(bodies.last))
    let assistant = try #require(messages.first { $0["role"] as? String == "assistant" })
    #expect(assistant["reasoning"] as? String == "checking")
    let replayed = try SessionFixture.jsonValue(try #require(assistant["reasoning_details"]))
    #expect(replayed == .array(details.compactMap(JSONValue.parsed)))
    let calls = try #require(assistant["tool_calls"] as? [[String: Any]])
    #expect(calls.map { $0["id"] as? String } == ["call_fixture"])
    #expect((calls.first?["function"] as? [String: Any])?["name"] as? String == "fixture_echo")
    #expect(assistant["content"] == nil)
    let tool = try #require(messages.first { $0["role"] as? String == "tool" })
    #expect(tool["tool_call_id"] as? String == "call_fixture")
    #expect(tool["content"] as? String == "fixture tool result")
  }

  @Test func encryptedOnlyReasoningSurvivesTheNextUserTurn() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [
      .sse([
        #"{"choices":[{"delta":{"reasoning_details":[{"type":"reasoning.encrypted","data":"opaque-only","id":"rs_only"}]}}]}"#,
        #"{"choices":[{"delta":{"content":"first answer"},"finish_reason":"stop"}]}"#,
      ]),
      SessionFixture.textReply(["second answer"]),
    ])
    let session = LanguageModelSession(
      model: SessionFixture.model(id: "fixture/encrypted", transport: transport, reasoning: true)
    )
    _ = try await session.respond(to: "First turn")
    _ = try await session.respond(to: "Second turn")
    let messages = try SessionFixture.messages(try #require(await transport.requestBodies.last))
    let assistants = messages.filter { $0["role"] as? String == "assistant" }
    #expect(assistants.count == 1)
    let assistant = try #require(assistants.first)
    #expect(assistant["content"] as? String == "first answer")
    #expect((assistant["reasoning_details"] as? [[String: Any]])?.first?["data"] as? String == "opaque-only")
  }

  @Test func http200StreamFailureReachesSessionCaller() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [
      .sse([
        #"{"choices":[{"delta":{"content":"partial"}}]}"#,
        #"{"error":{"code":"server_error","message":"Fixture provider disconnected"},"choices":[{"delta":{},"finish_reason":"error"}]}"#,
      ])
    ])
    let session = LanguageModelSession(
      model: SessionFixture.model(id: "fixture/error", transport: transport)
    )
    do {
      _ = try await session.respond(to: "Fail the stream")
      Issue.record("HTTP 200 streaming error was treated as success")
    } catch let error as OpenRouterError {
      #expect(error == .upstream(message: "Fixture provider disconnected"))
    }
  }
}
