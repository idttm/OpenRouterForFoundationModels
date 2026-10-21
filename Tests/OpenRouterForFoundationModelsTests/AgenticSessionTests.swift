import Foundation
import FoundationModels
import Testing

@testable import OpenRouterAPI
@_spi(Testing) @testable import OpenRouterForFoundationModels

/// Multi-step behaviour through a real `LanguageModelSession` and the
/// production executor, with HTTP scripted through the public transport hook.
@Suite
struct AgenticSessionTests {
  @Generable
  struct Plan: Equatable, Sendable {
    let title: String
    let days: Int
  }

  private func toolCallReply(
    calls: [(id: String, value: String)],
    usage: String = #"{"prompt_tokens":10,"completion_tokens":5,"total_tokens":15}"#
  ) -> ScriptedOpenRouterTransport.Reply {
    let entries = calls.enumerated().map { index, call in
      let arguments = SessionFixture.json(#"{"value":"\#(call.value)"}"#)
      return #"{"index":\#(index),"id":"\#(call.id)","type":"function","function":{"name":"fixture_echo","arguments":\#(arguments)}}"#
    }
    return .sse([
      #"{"id":"gen-tools","model":"fixture/tools","choices":[{"delta":{"tool_calls":[\#(entries.joined(separator: ","))]}}]}"#,
      #"{"choices":[{"delta":{},"finish_reason":"tool_calls"}],"usage":\#(usage)}"#,
    ])
  }

  // MARK: - P1: a model given by id works

  @Test func readmeQuickStartModelSendsReasoningToolsAndSchemaWithoutThrowing() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [
      SessionFixture.textReply(["Day 1: …"]),
      SessionFixture.textReply([#"{"title":"Buenos Aires","days":4}"#]),
    ])
    // README quick start, verbatim apart from the key and the transport.
    let model = OpenRouterLanguageModel(
      name: "anthropic/claude-sonnet-5",
      auth: .apiKey("sk-or-test"),
      reasoning: .effort(.high),
      transport: transport
    )
    #expect(model.capabilities.contains(.toolCalling))
    #expect(model.capabilities.contains(.reasoning))
    #expect(model.capabilities.contains(.guidedGeneration))
    #expect(!model.model.isCatalogBacked)

    let session = LanguageModelSession(model: model, tools: [FixtureEchoTool()])
    let response = try await session.respond(to: "Plan a 4-day trip to Buenos Aires.")
    #expect(response.content == "Day 1: …")

    let plan = try await session.respond(to: "As a plan.", generating: Plan.self)
    #expect(plan.content == Plan(title: "Buenos Aires", days: 4))

    let bodies = await transport.requestBodies
    #expect(bodies.count == 2)
    let first = try SessionFixture.object(bodies[0])
    #expect(first["model"] as? String == "anthropic/claude-sonnet-5")
    #expect((first["reasoning"] as? [String: Any])?["effort"] as? String == "high")
    let tools = try #require(first["tools"] as? [[String: Any]])
    #expect(tools.count == 1)
    #expect(tools.first?["type"] as? String == "function")
    #expect((tools.first?["function"] as? [String: Any])?["name"] as? String == "fixture_echo")

    let second = try SessionFixture.object(bodies[1])
    #expect((second["response_format"] as? [String: Any])?["type"] as? String == "json_schema")
    #expect((second["reasoning"] as? [String: Any])?["effort"] as? String == "high")
  }

  // MARK: - P1: pairing of tool calls and results

  @Test func parallelToolCallsAreReplayedWithMatchingResults() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [
      toolCallReply(calls: [(id: "call_p1", value: "alpha"), (id: "call_p2", value: "beta")]),
      SessionFixture.textReply(["both done"]),
    ])
    let session = LanguageModelSession(
      model: SessionFixture.model(id: "fixture/tools", transport: transport),
      tools: [FixtureEchoTool()]
    )
    let response = try await session.respond(to: "Echo alpha and beta.")
    #expect(response.content == "both done")

    let messages = try SessionFixture.messages(try #require(await transport.requestBodies.last))
      .filter { $0["role"] as? String != "system" }
    #expect(messages.map { $0["role"] as? String } == ["user", "assistant", "tool", "tool"])
    let calls = try #require(messages[1]["tool_calls"] as? [[String: Any]])
    #expect(calls.compactMap { $0["id"] as? String } == ["call_p1", "call_p2"])
    var results: [String: String] = [:]
    for message in messages where message["role"] as? String == "tool" {
      if let id = message["tool_call_id"] as? String { results[id] = message["content"] as? String }
    }
    #expect(results == ["call_p1": "alpha", "call_p2": "beta"])
  }

  @Test func trimmedToolOutputNeverLeavesAnOrphanCall() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [
      toolCallReply(calls: [(id: "call_trim", value: "kept")]),
      SessionFixture.textReply(["tool completed"]),
      SessionFixture.textReply(["after trim"]),
    ])
    let session = LanguageModelSession(
      model: SessionFixture.model(id: "fixture/tools", transport: transport),
      tools: [FixtureEchoTool()]
    )
    _ = try await session.respond(to: "Use the tool.")

    // iOS 27 transcripts are editable: the host drops the tool result.
    session.transcript.removeAll { entry in
      if case .toolOutput = entry { return true }
      return false
    }
    let after = try await session.respond(to: "Continue.")
    #expect(after.content == "after trim")

    let messages = try SessionFixture.messages(try #require(await transport.requestBodies.last))
      .filter { $0["role"] as? String != "system" }
    #expect(!messages.contains { $0["tool_calls"] != nil })
    #expect(!messages.contains { $0["role"] as? String == "tool" })
    #expect(messages.map { $0["role"] as? String } == ["user", "assistant", "user"])
    #expect(messages[1]["content"] as? String == "tool completed")
  }

  @Test func trimmedToolCallNeverLeavesAnOrphanResult() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [
      toolCallReply(calls: [(id: "call_gone", value: "orphan")]),
      SessionFixture.textReply(["tool completed"]),
      SessionFixture.textReply(["after trim"]),
    ])
    let session = LanguageModelSession(
      model: SessionFixture.model(id: "fixture/tools", transport: transport),
      tools: [FixtureEchoTool()]
    )
    _ = try await session.respond(to: "Use the tool.")

    session.transcript.removeAll { entry in
      if case .toolCalls = entry { return true }
      return false
    }
    _ = try await session.respond(to: "Continue.")

    let messages = try SessionFixture.messages(try #require(await transport.requestBodies.last))
      .filter { $0["role"] as? String != "system" }
    #expect(!messages.contains { $0["role"] as? String == "tool" })
    #expect(!messages.contains { $0["tool_calls"] != nil })
    #expect(messages.map { $0["role"] as? String } == ["user", "assistant", "user"])
  }

  // MARK: - Usage and cost over tool rounds

  @Test func usageAndCostAddUpOverToolRoundsAndTurns() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [
      toolCallReply(
        calls: [(id: "call_cost", value: "x")],
        usage: #"{"prompt_tokens":10,"completion_tokens":5,"total_tokens":15,"cost":0.25,"is_byok":false,"prompt_tokens_details":{"cached_tokens":1}}"#
      ),
      SessionFixture.textReply(
        ["round two"],
        usage: #"{"prompt_tokens":20,"completion_tokens":7,"total_tokens":27,"cost":0.5,"prompt_tokens_details":{"cached_tokens":2},"completion_tokens_details":{"reasoning_tokens":3}}"#
      ),
      SessionFixture.textReply(
        ["next turn"],
        usage: #"{"prompt_tokens":4,"completion_tokens":1,"total_tokens":5,"cost":0.125}"#
      ),
    ])
    let session = LanguageModelSession(
      model: SessionFixture.model(id: "fixture/tools", transport: transport),
      tools: [FixtureEchoTool()]
    )

    let first = try await session.respond(to: "Spend two rounds.")
    #expect(first.content == "round two")

    // Tokens: the session sums both rounds.
    #expect(session.usage.input.totalTokenCount == 30)
    #expect(session.usage.input.cachedTokenCount == 3)
    #expect(session.usage.output.totalTokenCount == 12)
    #expect(session.usage.output.reasoningTokenCount == 3)

    // Cost: the last round's usage carries its own cost and the turn total.
    let stepCost = first.usage.metadata[OpenRouterUsageMetadata.cost]?.kind
    #expect(stepCost == .number(0.5))
    #expect(OpenRouterUsageMetadata.costOfTurn(from: first.usage) == 0.75)
    #expect(OpenRouterUsageMetadata.totalCost(in: session.transcript) == 0.75)

    // The tool round recorded its cost on its call and created no empty response.
    let calls = session.transcript.compactMap { entry -> Transcript.ToolCalls? in
      if case .toolCalls(let calls) = entry { return calls }
      return nil
    }
    #expect(calls.first?.first?.metadata[OpenRouterUsageMetadata.cost]?.kind == .number(0.25))
    #expect(calls.first?.first?.metadata[OpenRouterUsageMetadata.isBYOK]?.kind == .bool(false))
    let responses = session.transcript.compactMap { entry -> Transcript.Response? in
      if case .response(let response) = entry { return response }
      return nil
    }
    #expect(responses.count == 1)
    #expect(responses.allSatisfy { !$0.segments.isEmpty })

    let second = try await session.respond(to: "One more.")
    #expect(second.content == "next turn")
    #expect(OpenRouterUsageMetadata.costOfTurn(from: second.usage) == 0.125)
    #expect(OpenRouterUsageMetadata.totalCost(in: session.transcript) == 0.875)
    #expect(session.usage.input.totalTokenCount == 34)
    #expect(session.usage.output.totalTokenCount == 13)
  }

  // MARK: - Reasoning fragments merged by index

  @Test func fragmentedReasoningIsReplayedAsMergedBlocks() async throws {
    let arguments = SessionFixture.json(#"{"value":"v"}"#)
    let transport = ScriptedOpenRouterTransport(replies: [
      .sse([
        #"{"choices":[{"delta":{"reasoning_details":[{"type":"reasoning.text","text":"Let ","format":"anthropic-claude-v1","index":0}]}}]}"#,
        #"{"choices":[{"delta":{"reasoning_details":[{"type":"reasoning.text","text":"me think","index":0}]}}]}"#,
        #"{"choices":[{"delta":{"reasoning_details":[{"type":"reasoning.text","signature":"sig-1","index":0}]}}]}"#,
        #"{"choices":[{"delta":{"reasoning_details":[{"type":"reasoning.encrypted","data":"enc-a","id":"rs_1","index":1}]}}]}"#,
        #"{"choices":[{"delta":{"reasoning_details":[{"type":"reasoning.encrypted","data":"enc-b","index":1}]}}]}"#,
        #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_r","type":"function","function":{"name":"fixture_echo","arguments":\#(arguments)}}]},"finish_reason":"tool_calls"}]}"#,
      ]),
      SessionFixture.textReply(["thought through"]),
    ])
    let session = LanguageModelSession(
      model: SessionFixture.model(id: "fixture/reasoning", transport: transport, reasoning: true),
      tools: [FixtureEchoTool()]
    )
    _ = try await session.respond(to: "Think, then use the tool.")

    let messages = try SessionFixture.messages(try #require(await transport.requestBodies.last))
    let assistant = try #require(messages.first { $0["role"] as? String == "assistant" })
    #expect(assistant["reasoning"] as? String == "Let me think")
    let replayed = try SessionFixture.jsonValue(try #require(assistant["reasoning_details"]))
    let merged = try #require(
      JSONValue.parsed(
        #"[{"type":"reasoning.text","text":"Let me think","format":"anthropic-claude-v1","signature":"sig-1","index":0},{"type":"reasoning.encrypted","data":"enc-aenc-b","id":"rs_1","index":1}]"#
      )
    )
    #expect(replayed == merged)
    #expect((assistant["tool_calls"] as? [[String: Any]])?.first?["id"] as? String == "call_r")
  }

  // MARK: - Errors are FoundationModels errors

  private func failingSession(
    _ reply: ScriptedOpenRouterTransport.Reply
  ) -> LanguageModelSession {
    let transport = ScriptedOpenRouterTransport(replies: [reply])
    return LanguageModelSession(model: SessionFixture.model(id: "fixture/errors", transport: transport))
  }

  private func respondError(_ reply: ScriptedOpenRouterTransport.Reply) async -> (any Error)? {
    do {
      _ = try await failingSession(reply).respond(to: "Fail.")
      return nil
    } catch {
      return error
    }
  }

  @Test func rateLimitCarriesTheRetryAfterResetDate() async throws {
    let before = Date()
    let error = await respondError(
      .error(
        status: 429,
        body: #"{"error":{"code":429,"message":"Rate limited upstream"}}"#,
        headers: ["Retry-After": "30"]
      )
    )
    guard case .rateLimited(let detail)? = error as? LanguageModelError else {
      Issue.record("expected rateLimited, got \(String(describing: error))")
      return
    }
    let reset = try #require(detail.resetDate)
    #expect(reset.timeIntervalSince(before) >= 29 && reset.timeIntervalSince(before) <= 31 + Date().timeIntervalSince(before))
    let mapped = try #require(error as? LanguageModelError)
    #expect(mapped.openRouterStatusCode == 429)
    #expect(mapped.openRouterError == .http(status: 429, message: "Rate limited upstream"))
    #expect(detail.metadata[OpenRouterErrorMetadata.retryAfterSeconds] as? Double == 30)
  }

  @Test func rateLimitReadsAnHTTPDateRetryAfter() async throws {
    let error = await respondError(
      .error(
        status: 429,
        body: #"{"error":{"message":"slow down"}}"#,
        headers: ["Retry-After": "Wed, 21 Oct 2037 07:28:00 GMT"]
      )
    )
    guard case .rateLimited(let detail)? = error as? LanguageModelError else {
      Issue.record("expected rateLimited, got \(String(describing: error))")
      return
    }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "GMT"))
    let expected = calendar.date(
      from: DateComponents(year: 2037, month: 10, day: 21, hour: 7, minute: 28, second: 0)
    )
    #expect(detail.resetDate == expected)
  }

  @Test func requestTimeoutIsATimeout() async throws {
    let error = await respondError(
      .error(status: 408, body: #"{"error":{"code":408,"message":"Request timed out"}}"#)
    )
    guard case .timeout? = error as? LanguageModelError else {
      Issue.record("expected timeout, got \(String(describing: error))")
      return
    }
    #expect((error as? LanguageModelError)?.openRouterStatusCode == 408)
  }

  @Test func inStreamTimeoutCodeIsATimeout() async throws {
    let error = await respondError(
      .sse([#"{"error":{"code":408,"message":"Provider timed out"},"choices":[]}"#])
    )
    guard case .timeout? = error as? LanguageModelError else {
      Issue.record("expected timeout, got \(String(describing: error))")
      return
    }
    #expect((error as? LanguageModelError)?.openRouterStatusCode == 408)
  }

  @Test func moderation403IsAGuardrailViolationWithItsReasons() async throws {
    let error = await respondError(
      .error(
        status: 403,
        body: #"{"error":{"code":403,"message":"Your chosen model requires moderation and your input was flagged","metadata":{"reasons":["violence"],"flagged_input":"secret words","provider_name":"Fixture AI","model_slug":"fixture/errors"}}}"#
      )
    )
    guard case .guardrailViolation(let detail)? = error as? LanguageModelError else {
      Issue.record("expected guardrailViolation, got \(String(describing: error))")
      return
    }
    #expect(detail.metadata[OpenRouterErrorMetadata.moderationReasons] as? String == #"["violence"]"#)
    #expect(detail.metadata[OpenRouterErrorMetadata.providerName] as? String == "Fixture AI")
    #expect(detail.metadata[OpenRouterErrorMetadata.statusCode] as? Int == 403)
    // The flagged user text is not copied into the error.
    #expect(!detail.metadata.values.contains { ($0 as? String)?.contains("secret words") == true })
    #expect(!detail.debugDescription.contains("secret words"))
  }

  @Test func plain403StaysAPermissionError() async throws {
    let error = await respondError(
      .error(status: 403, body: #"{"error":{"code":403,"message":"Key is not allowed to use this model"}}"#)
    )
    #expect(error as? OpenRouterError == .permission(message: "Key is not allowed to use this model"))
  }

  @Test func contentFilterFinishIsAGuardrailViolation() async throws {
    let error = await respondError(
      .sse([#"{"choices":[{"delta":{"content":"par"},"finish_reason":"content_filter"}]}"#])
    )
    guard case .guardrailViolation? = error as? LanguageModelError else {
      Issue.record("expected guardrailViolation, got \(String(describing: error))")
      return
    }
  }

  @Test func credentialsCreditsAndServerErrorsStayOpenRouterErrors() async throws {
    let unauthorized = await respondError(
      .error(status: 401, body: #"{"error":{"code":401,"message":"No auth credentials found"}}"#)
    )
    #expect(unauthorized as? OpenRouterError == .missingOrInvalidCredential)

    let credits = await respondError(
      .error(status: 402, body: #"{"error":{"code":402,"message":"Insufficient credits"}}"#)
    )
    #expect(credits as? OpenRouterError == .insufficientCredits)

    let server = await respondError(
      .error(status: 502, body: #"{"error":{"code":502,"message":"Provider returned error"}}"#)
    )
    #expect(server as? OpenRouterError == .http(status: 502, message: "Provider returned error"))
  }

  // MARK: - Host transport hook

  @Test func transportHandleGivesEachModelItsOwnExecutorIdentity() {
    let one = ScriptedOpenRouterTransport()
    let two = ScriptedOpenRouterTransport()
    let a = OpenRouterLanguageModel(name: "org/m", auth: .apiKey("k"), transport: one)
    let b = OpenRouterLanguageModel(name: "org/m", auth: .apiKey("k"), transport: two)
    let copy = a
    let network = OpenRouterLanguageModel(name: "org/m", auth: .apiKey("k"))

    #expect(a.executorConfiguration != b.executorConfiguration)
    #expect(a.executorConfiguration == copy.executorConfiguration)
    #expect(a.executorConfiguration.transport != nil)
    #expect(network.executorConfiguration.transport == nil)
  }

  @Test func scriptedTransportReportsExhaustion() async throws {
    let transport = ScriptedOpenRouterTransport()
    let session = LanguageModelSession(model: SessionFixture.model(id: "fixture/empty", transport: transport))
    do {
      _ = try await session.respond(to: "Anything.")
      Issue.record("expected a failure when no reply is scripted")
    } catch {
      #expect((await transport.requests).count == 1)
    }
  }
}
