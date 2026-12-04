import Foundation
import FoundationModels
import Testing

@testable import OpenRouterAPI
@testable import OpenRouterForFoundationModels

@Suite struct ToolPairingAndIdOnlyModelTests {
  // MARK: - Helpers

  private func text(_ s: String) -> Transcript.Segment {
    .text(Transcript.TextSegment(content: s))
  }

  private func prompt(_ s: String) -> Transcript.Entry {
    .prompt(Transcript.Prompt(segments: [text(s)], options: GenerationOptions()))
  }

  private func response(_ s: String) -> Transcript.Entry {
    .response(Transcript.Response(segments: [text(s)]))
  }

  private func calls(_ ids: [String]) throws -> Transcript.Entry {
    .toolCalls(
      Transcript.ToolCalls(
        try ids.map {
          Transcript.ToolCall(id: $0, toolName: "clock", arguments: try GeneratedContent(json: "{}"))
        }
      )
    )
  }

  private func output(_ id: String, _ body: String) -> Transcript.Entry {
    .toolOutput(Transcript.ToolOutput(id: id, toolName: "clock", segments: [text(body)]))
  }

  private func request(
    _ entries: [Transcript.Entry],
    tools: [Transcript.ToolDefinition] = [],
    schema: GenerationSchema? = nil,
    context: ContextOptions = ContextOptions()
  ) -> LanguageModelExecutorGenerationRequest {
    LanguageModelExecutorGenerationRequest(
      id: UUID(),
      transcript: Transcript(entries: entries),
      enabledTools: tools,
      schema: schema,
      generationOptions: GenerationOptions(),
      contextOptions: context,
      metadata: [:] as [String: String]
    )
  }

  private var toolModel: OpenRouterModel {
    OpenRouterModel(id: "org/tools", capabilities: .init(toolCalling: true), isCatalogBacked: true)
  }

  private func messages(_ entries: [Transcript.Entry]) throws -> [Message] {
    try RequestBuilder.build(from: request(entries), model: toolModel).request.messages
  }

  private func emptySchema() throws -> GenerationSchema {
    try GenerationSchema(root: DynamicGenerationSchema(name: "Args", properties: []), dependencies: [])
  }

  // MARK: - Pairing

  @Test func pairedCallAndResultAreSentTogether() throws {
    let built = try messages([prompt("time?"), try calls(["call_a"]), output("call_a", "12:00")])
    #expect(built.map(\.role) == [.user, .assistant, .tool])
    #expect(built[1].toolCalls?.map(\.id) == ["call_a"])
    #expect(built[2].toolCallID == "call_a")
  }

  @Test func toolOnlyAssistantIsEncodedWithoutContent() throws {
    let built = try RequestBuilder.build(
      from: request([prompt("time?"), try calls(["call_a"]), output("call_a", "12:00")]),
      model: toolModel
    )
    let data = try JSONEncoder().encode(built.request)
    let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let wire = try #require(object["messages"] as? [[String: Any]])
    #expect(wire[1]["role"] as? String == "assistant")
    #expect(wire[1].keys.contains("content") == false)
    #expect((wire[1]["tool_calls"] as? [[String: Any]])?.first?["id"] as? String == "call_a")
    #expect(wire[2]["tool_call_id"] as? String == "call_a")
  }

  @Test func orphanCallIsDroppedAndAnEmptyAssistantWithIt() throws {
    // The host removed the tool output; the next user turn follows the call.
    let built = try messages([prompt("time?"), try calls(["call_a"]), prompt("never mind")])
    #expect(built.map(\.role) == [.user, .user])
    #expect(built.allSatisfy { $0.toolCalls == nil })
  }

  @Test func orphanCallIsDroppedButTheAssistantTextStays() throws {
    let built = try messages([
      prompt("time?"), response("Let me check."), try calls(["call_a"]), prompt("never mind"),
    ])
    #expect(built.map(\.role) == [.user, .assistant, .user])
    #expect(built[1].content?.textValue == "Let me check.")
    #expect(built[1].toolCalls == nil)
  }

  @Test func orphanResultIsDropped() throws {
    // The host removed the call; its output is left after the user prompt.
    let built = try messages([prompt("time?"), output("call_a", "12:00"), response("It is noon.")])
    #expect(built.map(\.role) == [.user, .assistant])
    #expect(built[1].content?.textValue == "It is noon.")
  }

  @Test func onlyAnsweredCallsOfAParallelStepAreKept() throws {
    let built = try messages([
      prompt("two things"), try calls(["call_a", "call_b"]), output("call_b", "B"), response("done"),
    ])
    #expect(built.map(\.role) == [.user, .assistant, .tool, .assistant])
    #expect(built[1].toolCalls?.map(\.id) == ["call_b"])
    #expect(built[2].toolCallID == "call_b")
    #expect(built[2].content?.textValue == "B")
  }

  @Test func resultForAnEarlierStepsCallIsAnOrphan() throws {
    let built = try messages([
      prompt("first"), try calls(["call_a"]), output("call_a", "A"),
      try calls(["call_b"]), output("call_a", "A again"), output("call_b", "B"),
    ])
    #expect(built.map(\.role) == [.user, .assistant, .tool, .assistant, .tool])
    #expect(built[3].toolCalls?.map(\.id) == ["call_b"])
    #expect(built[4].toolCallID == "call_b")
    #expect(built[4].content?.textValue == "B")
  }

  @Test func duplicateIDsKeepTheFirstCallAndResult() throws {
    let built = try messages([
      prompt("dup"), try calls(["call_a", "call_a"]), output("call_a", "first"), output("call_a", "second"),
    ])
    #expect(built.map(\.role) == [.user, .assistant, .tool])
    #expect(built[1].toolCalls?.map(\.id) == ["call_a"])
    #expect(built[2].content?.textValue == "first")
  }

  // MARK: - Id-only models

  @Test func idOnlyModelBuildsToolsSchemaAndReasoningInStrictMode() throws {
    let tool = try Transcript.ToolDefinition(name: "clock", description: "time", parameters: emptySchema())
    let built = try RequestBuilder.build(
      from: request(
        [prompt("plan")],
        tools: [tool],
        schema: try emptySchema(),
        context: ContextOptions(reasoningLevel: .deep)
      ),
      model: OpenRouterModel(id: "anthropic/claude-sonnet-5"),
      fixedReasoning: .effort(.high),
      strictCapabilities: true
    )
    #expect(built.request.model == "anthropic/claude-sonnet-5")
    #expect(built.request.tools?.compactMap(\.functionTool?.function.name) == ["clock"])
    #expect(built.request.reasoning?.effort == .high)
    guard case .jsonSchema? = built.request.responseFormat else {
      Issue.record("expected a json_schema response_format for an id-only model")
      return
    }
  }

  @Test func explicitCapabilitiesStayAuthoritative() throws {
    let tool = try Transcript.ToolDefinition(name: "clock", description: "time", parameters: emptySchema())
    let error = #expect(throws: LanguageModelError.self) {
      _ = try RequestBuilder.build(
        from: request([prompt("plan")], tools: [tool]),
        model: OpenRouterModel(id: "org/plain", capabilities: .unknown),
        strictCapabilities: true
      )
    }
    guard case .unsupportedCapability(let detail)? = error else {
      Issue.record("expected unsupportedCapability, got \(String(describing: error))")
      return
    }
    #expect(detail.capability == .toolCalling)
  }

  @Test func autoAndFreeRoutersAreIdOnly() {
    #expect(OpenRouterModel.auto.capabilities == .permissiveUnknown)
    #expect(OpenRouterModel.free.capabilities == .permissiveUnknown)
    #expect(OpenRouterModel.free.isFree)
  }
}
