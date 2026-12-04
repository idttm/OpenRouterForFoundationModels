import Foundation
import FoundationModels
import Synchronization
import Testing

@testable import OpenRouterAPI
@_spi(Testing) @testable import OpenRouterForFoundationModels

/// `OpenRouterRequestOptions.stepPolicy`: per-request tools, `tool_choice`,
/// `parallel_tool_calls` and a one-off instruction, asserted on the request
/// bodies the builder and a real `LanguageModelSession` send.
@Suite struct StepPolicyTests {
  // MARK: - Fixtures

  /// Records what a policy saw, from any thread the executor runs on.
  final class Recorder: Sendable {
    private let contexts = Mutex<[OpenRouterStepContext]>([])

    func record(_ context: OpenRouterStepContext) {
      contexts.withLock { $0.append(context) }
    }

    var all: [OpenRouterStepContext] {
      contexts.withLock { $0 }
    }
  }

  /// Counts policy calls.
  final class Counter: Sendable {
    private let count = Mutex(0)

    func next() -> Int {
      count.withLock { value in
        value += 1
        return value
      }
    }

    var value: Int {
      count.withLock { $0 }
    }
  }

  private func text(_ value: String) -> Transcript.Segment {
    .text(Transcript.TextSegment(content: value))
  }

  private func prompt(_ value: String) -> Transcript.Entry {
    .prompt(Transcript.Prompt(segments: [text(value)], options: GenerationOptions()))
  }

  private func instructions(_ value: String) -> Transcript.Entry {
    .instructions(Transcript.Instructions(segments: [text(value)], toolDefinitions: []))
  }

  private func response(_ value: String) -> Transcript.Entry {
    .response(Transcript.Response(segments: [text(value)]))
  }

  private func reasoning(_ value: String) -> Transcript.Entry {
    .reasoning(Transcript.Reasoning(segments: [text(value)]))
  }

  private func calls(_ calls: [(id: String, name: String)]) throws -> Transcript.Entry {
    .toolCalls(
      Transcript.ToolCalls(
        try calls.map {
          Transcript.ToolCall(id: $0.id, toolName: $0.name, arguments: try GeneratedContent(json: "{}"))
        }
      )
    )
  }

  private func output(_ id: String, _ name: String, _ body: String = "ok") -> Transcript.Entry {
    .toolOutput(Transcript.ToolOutput(id: id, toolName: name, segments: [text(body)]))
  }

  private func toolDefinition(_ name: String) throws -> Transcript.ToolDefinition {
    let root = DynamicGenerationSchema(name: "Args", properties: [])
    let parameters = try GenerationSchema(root: root, dependencies: [])
    return Transcript.ToolDefinition(name: name, description: "demo", parameters: parameters)
  }

  private func request(
    _ entries: [Transcript.Entry],
    tools: [String] = [],
    mode: GenerationOptions.ToolCallingMode? = nil
  ) throws -> LanguageModelExecutorGenerationRequest {
    var options = GenerationOptions()
    if let mode { options = GenerationOptions(toolCallingMode: mode) }
    let definitions = try tools.map { try toolDefinition($0) }
    return LanguageModelExecutorGenerationRequest(
      id: UUID(),
      transcript: Transcript(entries: entries),
      enabledTools: definitions,
      schema: nil,
      generationOptions: options,
      contextOptions: ContextOptions(),
      metadata: [:] as [String: String]
    )
  }

  private var toolModel: OpenRouterModel {
    OpenRouterModel(id: "org/tools", capabilities: .init(toolCalling: true), isCatalogBacked: true)
  }

  /// Builds `request` with a policy that always returns `decision` (`nil`: no policy).
  private func build(
    _ request: LanguageModelExecutorGenerationRequest,
    decision: OpenRouterStepDecision?,
    model: OpenRouterModel? = nil,
    options: OpenRouterRequestOptions = .default
  ) throws -> ChatCompletionRequest {
    var options = options
    options.stepPolicy = decision.map { fixed in OpenRouterStepPolicy { _ in fixed } }
    return try RequestBuilder.build(from: request, model: model ?? toolModel, options: options).request
  }

  private func body(_ request: ChatCompletionRequest) throws -> [String: Any] {
    try SessionFixture.object(try RequestBodyEncoder.encode(request))
  }

  private func toolNames(_ request: ChatCompletionRequest) -> [String] {
    (request.tools ?? []).compactMap(\.functionTool?.function.name)
  }

  private func toolCallReply(id: String, value: String) -> ScriptedOpenRouterTransport.Reply {
    let arguments = SessionFixture.json(#"{"value":"\#(value)"}"#)
    return .sse([
      #"{"id":"gen-tools","model":"fixture/tools","choices":[{"delta":{"tool_calls":[{"index":0,"id":"\#(id)","type":"function","function":{"name":"fixture_echo","arguments":\#(arguments)}}]}}]}"#,
      #"{"choices":[{"delta":{},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":10,"completion_tokens":5,"total_tokens":15}}"#,
    ])
  }

  /// Every text segment the transcript stores.
  private func storedTexts(_ transcript: Transcript) -> [String] {
    transcript.flatMap { entry -> [String] in
      let segments: [Transcript.Segment]
      switch entry {
      case .instructions(let value): segments = value.segments
      case .prompt(let value): segments = value.segments
      case .response(let value): segments = value.segments
      case .toolOutput(let value): segments = value.segments
      default: segments = []
      }
      return segments.compactMap {
        if case .text(let value) = $0 { return value.content }
        return nil
      }
    }
  }

  // MARK: - Tools

  @Test func onlyKeepsEnabledToolsInTheirOrderAndIgnoresUnknownNames() throws {
    let req = try request([prompt("hi")], tools: ["alpha", "beta", "gamma"])

    let only = try build(req, decision: .init(tools: .only(["gamma", "missing", "alpha"])))
    #expect(toolNames(only) == ["alpha", "gamma"])

    let all = try build(req, decision: .init(tools: .all))
    #expect(toolNames(all) == ["alpha", "beta", "gamma"])

    let unknownOnly = try build(req, decision: .init(tools: .only(["missing"])))
    #expect(unknownOnly.tools == nil)
  }

  @Test func noToolsLeftSendsNeitherToolsNorToolChoice() throws {
    let req = try request([prompt("hi")], tools: ["alpha"], mode: .required)
    let decision = OpenRouterStepDecision(tools: .none, toolChoice: .required, parallelToolCalls: true)

    let object = try body(try build(req, decision: decision))
    #expect(object["tools"] == nil)
    #expect(object["tool_choice"] == nil)
    #expect(object["parallel_tool_calls"] == nil)

    // A decision that keeps the tools still sends the inherited choice.
    let kept = try build(req, decision: .init(tools: .all))
    #expect(kept.toolChoice == .required)
  }

  // MARK: - tool_choice

  @Test func toolChoiceOverridesGenerationOptions() throws {
    let cases: [(GenerationOptions.ToolCallingMode, OpenRouterStepDecision.ToolChoice, ToolChoice?)] = [
      (.required, .fromGenerationOptions, .required),
      (.disallowed, .fromGenerationOptions, Optional(ToolChoice.disabled)),
      (.allowed, .fromGenerationOptions, nil),
      (.disallowed, .required, .required),
      (.disallowed, .auto, .auto),
      (.required, OpenRouterStepDecision.ToolChoice.none, Optional(ToolChoice.disabled)),
      (.allowed, .function("beta"), .function(name: "beta")),
    ]
    for (mode, choice, expected) in cases {
      let req = try request([prompt("hi")], tools: ["alpha", "beta"], mode: mode)
      let built = try build(req, decision: .init(toolChoice: choice))
      #expect(built.toolChoice == expected, "\(mode) + \(choice)")
      #expect(toolNames(built) == ["alpha", "beta"])
    }

    let req = try request([prompt("hi")], tools: ["alpha", "beta"])
    let wire = try body(try build(req, decision: .init(toolChoice: .function("beta"))))
    let choice = try #require(wire["tool_choice"] as? [String: Any])
    #expect(choice["type"] as? String == "function")
    #expect((choice["function"] as? [String: Any])?["name"] as? String == "beta")
  }

  @Test func functionChoiceForAToolNotSentFallsBackToNoToolChoice() throws {
    let req = try request([prompt("hi")], tools: ["alpha", "beta"], mode: .required)

    // Enabled, but the decision does not send it.
    let dropped = try build(req, decision: .init(tools: .only(["alpha"]), toolChoice: .function("beta")))
    #expect(toolNames(dropped) == ["alpha"])
    #expect(dropped.toolChoice == nil)

    // Never enabled: the policy cannot add it either.
    let unknown = try build(req, decision: .init(toolChoice: .function("gamma")))
    #expect(toolNames(unknown) == ["alpha", "beta"])
    #expect(unknown.toolChoice == nil)
    #expect(try body(unknown)["tool_choice"] == nil)
  }

  // MARK: - parallel_tool_calls

  @Test func parallelToolCallsIsSentOnlyWhenSetAndToolsAreSent() throws {
    let withTools = try request([prompt("hi")], tools: ["alpha"])
    #expect(try body(try build(withTools, decision: .init(parallelToolCalls: false)))["parallel_tool_calls"] as? Bool == false)
    #expect(try body(try build(withTools, decision: .init(parallelToolCalls: true)))["parallel_tool_calls"] as? Bool == true)
    #expect(try body(try build(withTools, decision: .init()))["parallel_tool_calls"] == nil)

    let withoutTools = try request([prompt("hi")])
    #expect(try body(try build(withoutTools, decision: .init(parallelToolCalls: false)))["parallel_tool_calls"] == nil)
  }

  // MARK: - Instruction

  @Test func instructionIsAFinalSystemMessageAndNeverACacheBreakpoint() throws {
    let entries: [Transcript.Entry] = try [
      instructions("Be brief."), prompt("Hi"), calls([("call_1", "alpha")]), output("call_1", "alpha", "42"),
    ]
    let req = try request(entries, tools: ["alpha"])
    let anthropic = OpenRouterModel(
      id: "anthropic/claude-fixture",
      capabilities: .init(toolCalling: true),
      isCatalogBacked: true
    )
    let caching = OpenRouterRequestOptions(promptCaching: .automatic)

    let built = try build(
      req,
      decision: .init(instruction: "  Answer now, without tools.  "),
      model: anthropic,
      options: caching
    )
    #expect(built.messages.map(\.role) == [.system, .user, .assistant, .tool, .system])
    #expect(built.messages.last?.content?.textValue == "Answer now, without tools.")
    #expect(built.messages.first?.content?.textValue == "Be brief.")

    let messages = try #require(try body(built)["messages"] as? [[String: Any]])
    // The instructions carry the breakpoint (content parts); the one-off message is plain text.
    #expect(messages.first?["content"] is [[String: Any]])
    #expect(messages.last?["content"] as? String == "Answer now, without tools.")

    let blank = try build(req, decision: .init(instruction: " \n "), model: anthropic, options: caching)
    #expect(blank.messages.map(\.role) == [.system, .user, .assistant, .tool])
  }

  // MARK: - Context

  @Test func contextCountsModelResponsesAndToolCallsSinceTheLatestPrompt() throws {
    let tools = try ["alpha", "beta", "gamma"].map { try toolDefinition($0) }
    let earlier: [Transcript.Entry] = try [
      prompt("one"), calls([("c0", "alpha")]), output("c0", "alpha"), response("done"),
    ]
    let later: [Transcript.Entry] = try [
      prompt("two"),
      reasoning("think"), calls([("c1", "alpha"), ("c2", "beta")]),
      output("c1", "alpha"), output("c2", "beta"),
      calls([("c3", "gamma")]),
    ]

    let fresh = OpenRouterStepContext(transcript: Transcript(entries: earlier + [prompt("two")]), enabledTools: tools)
    #expect(fresh == OpenRouterStepContext(stepIndex: 0, enabledToolNames: ["alpha", "beta", "gamma"], toolCalls: []))

    let third = OpenRouterStepContext(transcript: Transcript(entries: earlier + later), enabledTools: tools)
    #expect(third.stepIndex == 2)
    #expect(
      third.toolCalls == [
        .init(name: "alpha", hasOutput: true, stepIndex: 0),
        .init(name: "beta", hasOutput: true, stepIndex: 0),
        .init(name: "gamma", hasOutput: false, stepIndex: 1),
      ]
    )
  }

  @Test func stepIndexAdvancesPerToolRoundAndRestartsAfterANewPrompt() async throws {
    let recorder = Recorder()
    let policy = OpenRouterStepPolicy { context in
      recorder.record(context)
      return .default
    }
    let transport = ScriptedOpenRouterTransport(replies: [
      toolCallReply(id: "call_1", value: "alpha"),
      toolCallReply(id: "call_2", value: "beta"),
      SessionFixture.textReply(["done"]),
      SessionFixture.textReply(["again"]),
    ])
    let session = LanguageModelSession(
      model: SessionFixture.model(
        id: "fixture/tools",
        transport: transport,
        options: OpenRouterRequestOptions(retry: .disabled, stepPolicy: policy)
      ),
      tools: [FixtureEchoTool()]
    )
    #expect(try await session.respond(to: "Echo twice.").content == "done")
    #expect(try await session.respond(to: "Again.").content == "again")

    let seen = recorder.all
    #expect(seen.map(\.stepIndex) == [0, 1, 2, 0])
    #expect(seen.allSatisfy { $0.enabledToolNames == ["fixture_echo"] })
    #expect(seen[0].toolCalls.isEmpty)
    #expect(seen[1].toolCalls == [.init(name: "fixture_echo", hasOutput: true, stepIndex: 0)])
    #expect(
      seen[2].toolCalls == [
        .init(name: "fixture_echo", hasOutput: true, stepIndex: 0),
        .init(name: "fixture_echo", hasOutput: true, stepIndex: 1),
      ]
    )
    #expect(seen[3].toolCalls.isEmpty)
    #expect(await transport.requestBodies.count == 4)
  }

  @Test func stringMetadataReachesTheContextOnEveryStepOfTheTurn() async throws {
    let recorder = Recorder()
    let policy = OpenRouterStepPolicy { context in
      recorder.record(context)
      return .default
    }
    let transport = ScriptedOpenRouterTransport(replies: [
      toolCallReply(id: "call_1", value: "alpha"),
      SessionFixture.textReply(["done"]),
      SessionFixture.textReply(["again"]),
    ])
    let session = LanguageModelSession(
      model: SessionFixture.model(
        id: "fixture/tools",
        transport: transport,
        options: OpenRouterRequestOptions(retry: .disabled, stepPolicy: policy)
      ),
      tools: [FixtureEchoTool()]
    )
    _ = try await session.respond(
      to: "Echo alpha.",
      metadata: ["app.turn": "turn-7", OpenRouterRequestMetadata.sessionID: "chat-1", "app.attempt": 3]
    )
    _ = try await session.respond(to: "Again.")

    let seen = recorder.all
    #expect(seen.map(\.stepIndex) == [0, 1, 0])
    let expected = ["app.turn": "turn-7", OpenRouterRequestMetadata.sessionID: "chat-1"]
    // The tool round and the answer see the turn's string entries; the number is left out.
    #expect(seen[0].metadata == expected)
    #expect(seen[1].metadata == expected)
    // A turn without metadata.
    #expect(seen[2].metadata.isEmpty)
  }

  // MARK: - Through a session

  @Test func policyShapesEachRequestOfOneTurnAndTheInstructionStaysOutOfHistory() async throws {
    let instruction = "Call fixture_echo once."
    let policy = OpenRouterStepPolicy { context in
      guard context.stepIndex == 0 else {
        // After the tool round: the answer, with no tools.
        return OpenRouterStepDecision(tools: .none)
      }
      return OpenRouterStepDecision(
        tools: .only(["fixture_echo"]),
        toolChoice: .required,
        parallelToolCalls: false,
        instruction: instruction
      )
    }
    let transport = ScriptedOpenRouterTransport(replies: [
      toolCallReply(id: "call_1", value: "alpha"),
      SessionFixture.textReply(["final"]),
    ])
    let session = LanguageModelSession(
      model: SessionFixture.model(
        id: "fixture/tools",
        transport: transport,
        options: OpenRouterRequestOptions(retry: .disabled, stepPolicy: policy)
      ),
      tools: [FixtureEchoTool()]
    )
    #expect(try await session.respond(to: "Echo alpha.").content == "final")

    let bodies = await transport.requestBodies
    #expect(bodies.count == 2)

    let first = try SessionFixture.object(bodies[0])
    #expect((first["tools"] as? [[String: Any]])?.count == 1)
    #expect(first["tool_choice"] as? String == "required")
    #expect(first["parallel_tool_calls"] as? Bool == false)
    let firstMessages = try SessionFixture.messages(bodies[0])
    #expect(firstMessages.last?["role"] as? String == "system")
    #expect(firstMessages.last?["content"] as? String == instruction)

    let second = try SessionFixture.object(bodies[1])
    #expect(second["tools"] == nil)
    #expect(second["tool_choice"] == nil)
    #expect(second["parallel_tool_calls"] == nil)
    let secondMessages = try SessionFixture.messages(bodies[1])
    #expect(secondMessages.map { $0["role"] as? String } == ["user", "assistant", "tool"])
    #expect(!secondMessages.contains { $0["content"] as? String == instruction })

    #expect(!storedTexts(session.transcript).contains { $0.contains(instruction) })
  }

  @Test func aRetryResendsTheSameDecision() async throws {
    let decisions = Counter()
    let policy = OpenRouterStepPolicy { _ in
      OpenRouterStepDecision(instruction: "Decision \(decisions.next()).")
    }
    var retry = OpenRouterRetryPolicy.default
    retry.environment = RetryEnvironment(sleep: { _ in }, random: { 0 })
    let transport = ScriptedOpenRouterTransport(replies: [
      .error(status: 503, body: #"{"error":{"code":503,"message":"No provider available"}}"#),
      SessionFixture.textReply(["recovered"]),
    ])
    let session = LanguageModelSession(
      model: SessionFixture.model(
        id: "fixture/retry",
        transport: transport,
        options: OpenRouterRequestOptions(retry: retry, stepPolicy: policy)
      )
    )
    #expect(try await session.respond(to: "Hi").content == "recovered")

    #expect(decisions.value == 1)
    let bodies = await transport.requestBodies
    #expect(bodies.count == 2)
    #expect(bodies.first == bodies.last, "the retry sent a different request")
    #expect(try SessionFixture.messages(bodies[1]).last?["content"] as? String == "Decision 1.")
  }

  // MARK: - Identity and defaults

  @Test func policiesAreEqualOnlyByIdentity() {
    let policy = OpenRouterStepPolicy { _ in .default }
    let copy = policy
    let twin = OpenRouterStepPolicy { _ in .default }
    #expect(policy == copy)
    #expect(policy.hashValue == copy.hashValue)
    #expect(policy != twin)

    let options = OpenRouterRequestOptions(stepPolicy: policy)
    #expect(options == OpenRouterRequestOptions(stepPolicy: copy))
    #expect(options != OpenRouterRequestOptions(stepPolicy: twin))
    #expect(options != .default)
    #expect(OpenRouterRequestOptions.default.stepPolicy == nil)
    #expect(Set([options, OpenRouterRequestOptions(stepPolicy: copy), OpenRouterRequestOptions(stepPolicy: twin)]).count == 2)

    #expect(OpenRouterStepDecision() == .default)
    #expect(OpenRouterStepDecision(tools: .none) != .default)
    #expect(OpenRouterStepDecision.default.toolChoice == .fromGenerationOptions)
  }

  @Test func withoutAPolicyTheBodyIsUnchanged() throws {
    // Byte for byte what 0.2.0 sent for this request.
    let plain = OpenRouterModel(id: "plain", capabilities: .init(), isCatalogBacked: true)
    let small = try request([instructions("Be brief."), prompt("Hi")])
    let pinned = #"{"messages":[{"content":"Be brief.","role":"system"},{"content":"Hi","role":"user"}],"model":"plain","stream":true}"#
    let unchanged = try RequestBodyEncoder.encode(try build(small, decision: nil, model: plain))
    #expect(String(decoding: unchanged, as: UTF8.self) == pinned)
    #expect(try RequestBodyEncoder.encode(try build(small, decision: .default, model: plain)) == unchanged)

    // Tools, an inherited tool_choice, a tool round, caching and a session id:
    // a `.default` decision sends the same bytes as no policy.
    let entries: [Transcript.Entry] = try [
      instructions("Be brief."), prompt("Hi"), calls([("call_1", "alpha")]), output("call_1", "alpha", "42"),
    ]
    let rich = try request(entries, tools: ["alpha", "beta"], mode: .required)
    let anthropic = OpenRouterModel(id: "anthropic/claude-fixture", capabilities: .init(toolCalling: true), isCatalogBacked: true)
    let options = OpenRouterRequestOptions(sessionID: "conversation-1", promptCaching: .automatic)
    let without = try RequestBodyEncoder.encode(try build(rich, decision: nil, model: anthropic, options: options))
    let withDefault = try RequestBodyEncoder.encode(try build(rich, decision: .default, model: anthropic, options: options))
    #expect(without == withDefault)
    let keys = try SessionFixture.object(without).keys.sorted()
    #expect(keys == ["messages", "model", "session_id", "stream", "tool_choice", "tools"])
  }
}
