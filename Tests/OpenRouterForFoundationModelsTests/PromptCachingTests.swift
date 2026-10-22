import Foundation
import FoundationModels
import Testing

@testable import OpenRouterAPI
@_spi(Testing) @testable import OpenRouterForFoundationModels

/// `session_id` sticky routing and `cache_control` breakpoints.
@Suite struct PromptCachingTests {
  // MARK: - Fixtures

  private func session(
    id: String,
    _ transport: ScriptedOpenRouterTransport,
    options: OpenRouterRequestOptions,
    tools: [any Tool] = []
  ) -> LanguageModelSession {
    LanguageModelSession(
      model: SessionFixture.model(id: id, transport: transport, options: options),
      tools: tools,
      instructions: Instructions("Stable instructions for every turn.")
    )
  }

  private func toolRound(id: String) -> ScriptedOpenRouterTransport.Reply {
    let arguments = SessionFixture.json(#"{"value":"v"}"#)
    return .sse([
      #"{"id":"gen-tools","choices":[{"delta":{"tool_calls":[{"index":0,"id":"\#(id)","type":"function","function":{"name":"fixture_echo","arguments":\#(arguments)}}]}}]}"#,
      #"{"choices":[{"delta":{},"finish_reason":"tool_calls"}]}"#,
    ])
  }

  private func occurrences(of needle: String, in body: Data) -> Int {
    SessionFixture.text(body).components(separatedBy: needle).count - 1
  }

  /// A framework request with instructions and one prompt, for builder-level checks.
  private func request(
    schema: GenerationSchema? = nil,
    metadata: [String: String] = [:]
  ) -> LanguageModelExecutorGenerationRequest {
    let instructions = Transcript.Instructions(
      segments: [.text(Transcript.TextSegment(content: "Stable instructions."))],
      toolDefinitions: []
    )
    let prompt = Transcript.Prompt(
      segments: [.text(Transcript.TextSegment(content: "Question."))],
      options: GenerationOptions()
    )
    return LanguageModelExecutorGenerationRequest(
      id: UUID(),
      transcript: Transcript(entries: [.instructions(instructions), .prompt(prompt)]),
      enabledTools: [],
      schema: schema,
      generationOptions: GenerationOptions(),
      contextOptions: ContextOptions(includeSchemaInPrompt: true),
      metadata: metadata
    )
  }

  // MARK: - Off by default

  @Test func nothingIsAddedUnlessConfigured() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [SessionFixture.textReply(["plain"])])
    let session = session(
      id: "anthropic/claude-fixture",
      transport,
      options: OpenRouterRequestOptions(retry: .disabled)
    )

    _ = try await session.respond(to: "Hi.")

    let body = try #require(await transport.requestBodies.first)
    #expect(try SessionFixture.object(body)["session_id"] == nil)
    #expect(occurrences(of: "cache_control", in: body) == 0)
    let system = try #require(try SessionFixture.messages(body).first)
    #expect(system["content"] as? String == "Stable instructions for every turn.")
  }

  // MARK: - session_id

  @Test func modelSessionIDRidesEveryToolRound() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [
      toolRound(id: "call_sticky"),
      SessionFixture.textReply(["done"]),
    ])
    let session = session(
      id: "fixture/tools",
      transport,
      options: OpenRouterRequestOptions(retry: .disabled, sessionID: "  chat-7 "),
      tools: [FixtureEchoTool()]
    )

    _ = try await session.respond(to: "Use the tool.")

    let bodies = await transport.requestBodies
    #expect(bodies.count == 2)
    for body in bodies {
      #expect(try SessionFixture.object(body)["session_id"] as? String == "chat-7")
    }
  }

  @Test func requestMetadataSessionIDWinsAndRidesTheToolRound() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [
      toolRound(id: "call_meta"),
      SessionFixture.textReply(["first"]),
      SessionFixture.textReply(["second"]),
    ])
    let session = session(
      id: "fixture/tools",
      transport,
      options: OpenRouterRequestOptions(retry: .disabled, sessionID: "model-wide"),
      tools: [FixtureEchoTool()]
    )

    _ = try await session.respond(
      to: "Use the tool.",
      metadata: [OpenRouterRequestMetadata.sessionID: "chat-42"]
    )
    _ = try await session.respond(to: "No override.")

    let ids = try await transport.requestBodies.map { try SessionFixture.object($0)["session_id"] as? String }
    #expect(ids == ["chat-42", "chat-42", "model-wide"])
  }

  // MARK: - cache_control

  @Test func anthropicGetsBreakpointsOnTheSystemPromptAndTheLastUserMessage() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [
      SessionFixture.textReply(["first answer"]),
      SessionFixture.textReply(["second answer"]),
    ])
    let session = session(
      id: "anthropic/claude-fixture",
      transport,
      options: OpenRouterRequestOptions(retry: .disabled, promptCaching: .automatic)
    )

    _ = try await session.respond(to: "First question.")
    _ = try await session.respond(to: "Second question.")

    let body = try #require(await transport.requestBodies.last)
    #expect(occurrences(of: "cache_control", in: body) == 2)
    let messages = try SessionFixture.messages(body)

    let systemParts = try #require(messages.first?["content"] as? [[String: Any]])
    #expect(systemParts.count == 1)
    #expect(systemParts.first?["type"] as? String == "text")
    #expect(systemParts.first?["text"] as? String == "Stable instructions for every turn.")
    let systemBreakpoint = try #require(systemParts.first?["cache_control"] as? [String: Any])
    #expect(systemBreakpoint["type"] as? String == "ephemeral")
    #expect(systemBreakpoint["ttl"] == nil)

    let users = messages.filter { $0["role"] as? String == "user" }
    #expect(users.first?["content"] as? String == "First question.")
    let lastParts = try #require(users.last?["content"] as? [[String: Any]])
    #expect(lastParts.last?["text"] as? String == "Second question.")
    #expect((lastParts.last?["cache_control"] as? [String: Any])?["type"] as? String == "ephemeral")

    let assistant = messages.first { $0["role"] as? String == "assistant" }
    #expect(assistant?["content"] as? String == "first answer")
  }

  @Test func oneHourTTLOnTheSystemPromptOnly() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [SessionFixture.textReply(["ok"])])
    let caching = OpenRouterPromptCaching(isEnabled: true, ttl: .oneHour, cachesLatestUserMessage: false)
    let session = session(
      id: "anthropic/claude-fixture",
      transport,
      options: OpenRouterRequestOptions(retry: .disabled, promptCaching: caching)
    )

    _ = try await session.respond(to: "Question.")

    let body = try #require(await transport.requestBodies.first)
    #expect(occurrences(of: "cache_control", in: body) == 1)
    let messages = try SessionFixture.messages(body)
    let systemParts = try #require(messages.first?["content"] as? [[String: Any]])
    #expect((systemParts.first?["cache_control"] as? [String: Any])?["ttl"] as? String == "1h")
    #expect(messages.last?["content"] as? String == "Question.")
  }

  @Test func breakpointsOnlyForFamiliesThatNeedThem() throws {
    let expectations: [(id: String, marked: Bool)] = [
      ("anthropic/claude-sonnet-5", true),
      ("~anthropic/claude-sonnet-latest", true),
      ("google/gemini-2.5-flash", true),
      ("qwen/qwen3-max", true),
      ("openai/gpt-5-mini", false),
      ("deepseek/deepseek-v4.1-flash", false),
      ("google/gemma-3-27b-it", false),
      ("openrouter/auto", false),
    ]
    let options = OpenRouterRequestOptions(promptCaching: .automatic)
    for (id, marked) in expectations {
      let built = try RequestBuilder.build(from: request(), model: OpenRouterModel(id: id), options: options)
      let body = try RequestBodyEncoder.encode(built.request)
      #expect((occurrences(of: "cache_control", in: body) == 2) == marked, "\(id)")
      #expect(OpenRouterPromptCaching.automatic.appliesTo(modelID: id) == marked, "\(id)")
      #expect(!OpenRouterPromptCaching.off.appliesTo(modelID: id))
    }
  }

  @Test func schemaHintKeepsTheSystemBreakpoint() throws {
    let schema = try GenerationSchema(
      root: DynamicGenerationSchema(
        name: "Answer",
        properties: [.init(name: "text", schema: DynamicGenerationSchema(type: String.self))]
      ),
      dependencies: []
    )
    let built = try RequestBuilder.build(
      from: request(schema: schema),
      model: OpenRouterModel(id: "anthropic/claude-sonnet-5"),
      options: OpenRouterRequestOptions(promptCaching: .automatic)
    )
    let system = try #require(built.request.messages.first)
    #expect(system.role == .system)
    #expect(system.cacheControl == CacheControl(type: "ephemeral"))
    #expect(system.content?.textValue.contains("Respond with a single JSON object") == true)
    #expect(system.content?.textValue.hasPrefix("Stable instructions.") == true)
  }

  @Test func emptyContentGetsNoBreakpoint() throws {
    var message = Message.system("")
    message.cacheControl = CacheControl()
    let data = try RequestBodyEncoder.encode(message)
    let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(object["content"] as? String == "")
    #expect(!SessionFixture.text(data).contains("cache_control"))
  }

  // MARK: - Cache usage reported

  @Test func cachedAndWrittenTokensReachTheResponseUsage() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [
      SessionFixture.textReply(
        ["cached"],
        usage: #"{"prompt_tokens":1500,"completion_tokens":3,"total_tokens":1503,"prompt_tokens_details":{"cached_tokens":1200,"cache_write_tokens":300}}"#
      )
    ])
    let session = session(
      id: "anthropic/claude-fixture",
      transport,
      options: OpenRouterRequestOptions(retry: .disabled, promptCaching: .automatic)
    )

    let response = try await session.respond(to: "Question.")

    #expect(response.usage.input.totalTokenCount == 1500)
    #expect(response.usage.input.cachedTokenCount == 1200)
    #expect(response.usage.metadata[OpenRouterUsageMetadata.cacheWriteTokens]?.kind == .number(300))
  }
}
