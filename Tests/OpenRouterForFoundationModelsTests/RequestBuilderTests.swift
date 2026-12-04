import CoreGraphics
import Foundation
import FoundationModels
import Testing

@testable import OpenRouterAPI
@testable import OpenRouterForFoundationModels

@Suite struct RequestBuilderTests {
  // MARK: - Helpers

  private func textSeg(_ s: String) -> Transcript.Segment {
    .text(Transcript.TextSegment(content: s))
  }

  private func structuredSeg(_ json: String) throws -> Transcript.Segment {
    .structure(
      Transcript.StructuredSegment(
        schemaName: "Payload",
        content: try GeneratedContent(json: json)
      )
    )
  }

  private func prompt(_ s: String) -> Transcript.Entry {
    .prompt(Transcript.Prompt(segments: [textSeg(s)], options: GenerationOptions()))
  }

  private func instructions(_ s: String) -> Transcript.Entry {
    .instructions(
      Transcript.Instructions(segments: [textSeg(s)], toolDefinitions: [])
    )
  }

  private func response(_ s: String) -> Transcript.Entry {
    .response(Transcript.Response(segments: [textSeg(s)]))
  }

  private func reasoning(_ s: String) -> Transcript.Entry {
    .reasoning(Transcript.Reasoning(segments: [textSeg(s)]))
  }

  private func toolCallsEntry(
    id: String = "call_1",
    toolName: String = "clock",
    argumentsJSON: String = #"{}"#
  ) throws -> Transcript.Entry {
    let call = Transcript.ToolCall(
      id: id,
      toolName: toolName,
      arguments: try GeneratedContent(json: argumentsJSON)
    )
    return .toolCalls(Transcript.ToolCalls([call]))
  }

  private func toolOutputEntry(
    id: String = "call_1",
    toolName: String = "clock",
    body: String
  ) -> Transcript.Entry {
    .toolOutput(
      Transcript.ToolOutput(
        id: id,
        toolName: toolName,
        segments: [textSeg(body)]
      )
    )
  }

  private func makeRequest(
    entries: [Transcript.Entry],
    tools: [Transcript.ToolDefinition] = [],
    schema: GenerationSchema? = nil,
    context: ContextOptions = ContextOptions(),
    generationOptions: GenerationOptions = GenerationOptions()
  ) -> LanguageModelExecutorGenerationRequest {
    LanguageModelExecutorGenerationRequest(
      id: UUID(),
      transcript: Transcript(entries: entries),
      enabledTools: tools,
      schema: schema,
      generationOptions: generationOptions,
      contextOptions: context,
      metadata: [:] as [String: String]
    )
  }

  private func emptyToolSchema() throws -> GenerationSchema {
    let root = DynamicGenerationSchema(name: "Args", properties: [])
    return try GenerationSchema(root: root, dependencies: [])
  }

  private func toolDef(_ name: String = "clock") throws -> Transcript.ToolDefinition {
    try Transcript.ToolDefinition(
      name: name,
      description: "demo",
      parameters: emptyToolSchema()
    )
  }

  /// 1×1 opaque PNG bitmap for vision attachment tests.
  private func tinyCGImage() -> CGImage {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
    let ctx = CGContext(
      data: nil,
      width: 1,
      height: 1,
      bitsPerComponent: 8,
      bytesPerRow: 4,
      space: colorSpace,
      bitmapInfo: bitmapInfo.rawValue
    )!
    ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
    return ctx.makeImage()!
  }

  private func imagePrompt(_ caption: String = "see this") -> Transcript.Entry {
    let attachment = Transcript.AttachmentSegment(
      content: .image(Transcript.ImageAttachment(tinyCGImage()))
    )
    return .prompt(
      Transcript.Prompt(
        segments: [textSeg(caption), .attachment(attachment)],
        options: GenerationOptions()
      )
    )
  }

  private var toolModel: OpenRouterModel {
    OpenRouterModel(
      id: "org/tools",
      capabilities: .init(toolCalling: true, guidedGeneration: true, reasoning: true),
      reasoning: .init(supportedEfforts: [.high, .medium, .low], defaultEffort: .medium),
      isCatalogBacked: true
    )
  }

  private var plainModel: OpenRouterModel {
    OpenRouterModel(
      id: "org/plain",
      capabilities: .init(toolCalling: false, guidedGeneration: false, vision: false),
      isCatalogBacked: true
    )
  }

  private var samplingModel: OpenRouterModel {
    OpenRouterModel(
      id: "org/sampling",
      capabilities: .init(samplingParams: true),
      isCatalogBacked: true
    )
  }

  private var visionModel: OpenRouterModel {
    OpenRouterModel(
      id: "org/vision",
      capabilities: .init(vision: true),
      isCatalogBacked: true
    )
  }

  // MARK: - Transcript mapping

  @Test func mixedTextStructureAndImagePreservesProjectionAndPartOrder() throws {
    let attachment = Transcript.AttachmentSegment(
      content: .image(Transcript.ImageAttachment(tinyCGImage()))
    )
    let segments: [Transcript.Segment] = [
      textSeg("before"),
      try structuredSeg(#"{"answer":"ok"}"#),
      .attachment(attachment),
      textSeg("after"),
    ]

    let projectedText = RequestBuilder.text(of: segments)
    #expect(projectedText.hasPrefix("before\n"))
    #expect(projectedText.contains("answer"))
    #expect(projectedText.hasSuffix("\nafter"))

    let content = try RequestBuilder.messageContent(from: segments)
    guard case .parts(let parts) = content else {
      Issue.record("expected ordered multipart content")
      return
    }
    #expect(parts.count == 4)
    guard parts.count == 4 else { return }

    guard case .text(let first) = parts[0] else {
      Issue.record("expected leading text part")
      return
    }
    #expect(first == "before")

    guard case .text(let structured) = parts[1] else {
      Issue.record("expected structured segment as text part")
      return
    }
    #expect(structured.contains("answer"))

    guard case .imageURL(let dataURL, _) = parts[2] else {
      Issue.record("expected image part in original position")
      return
    }
    #expect(dataURL.hasPrefix("data:image/png;base64,"))

    guard case .text(let last) = parts[3] else {
      Issue.record("expected trailing text part")
      return
    }
    #expect(last == "after")
  }

  @Test func mapsInstructionsPromptAndResponse() throws {
    let req = makeRequest(entries: [
      instructions("You are helpful."),
      prompt("Hello"),
      response("Hi there"),
      prompt("Again"),
    ])
    let built = try RequestBuilder.build(from: req, model: toolModel)
    let roles = built.request.messages.map(\.role)
    #expect(roles.first == .system)
    #expect(roles.contains(.user))
    #expect(roles.contains(.assistant))
    #expect(built.request.model == "org/tools")
    #expect(built.request.stream == true)

    if case .text(let sys)? = built.request.messages.first?.content {
      #expect(sys.contains("helpful"))
    } else {
      Issue.record("expected system text")
    }
  }

  @Test func attachesFallbackModelsChain() throws {
    let req = makeRequest(entries: [prompt("hi")])
    let built = try RequestBuilder.build(
      from: req,
      model: toolModel,
      fallbackModels: ["org/b", "org/c", "org/tools"]
    )
    #expect(built.request.models == ["org/tools", "org/b", "org/c"])
  }

  @Test func attachesProviderPluginsAndFixedReasoning() throws {
    let req = makeRequest(entries: [prompt("hi")])
    let built = try RequestBuilder.build(
      from: req,
      model: toolModel,
      provider: .init(zdr: true, sort: .throughput),
      fixedReasoning: .effort(.high),
      plugins: [.web(maxResults: 3)]
    )
    #expect(built.request.provider?.zdr == true)
    #expect(built.request.provider?.sort == .throughput)
    #expect(built.request.reasoning?.effort == .high)
    #expect(built.request.plugins?.map(\.id) == ["web"])
  }

  // MARK: - Tools strict / soft

  @Test func strictThrowsWhenToolsOnNonToolModel() throws {
    let req = makeRequest(entries: [prompt("hi")], tools: [try toolDef()])
    let error = #expect(throws: LanguageModelError.self) {
      _ = try RequestBuilder.build(
        from: req,
        model: plainModel,
        strictCapabilities: true
      )
    }
    guard case .unsupportedCapability(let detail)? = error else {
      Issue.record("expected unsupportedCapability, got \(String(describing: error))")
      return
    }
    #expect(detail.capability == .toolCalling)
    #expect(error?.openRouterError == .unsupportedCapability(detail.debugDescription))
  }

  @Test func nonStrictDropsToolsOnNonToolModel() throws {
    let req = makeRequest(entries: [prompt("hi")], tools: [try toolDef()])
    let built = try RequestBuilder.build(
      from: req,
      model: plainModel,
      strictCapabilities: false
    )
    #expect(built.request.tools == nil)
    #expect(built.request.toolChoice == nil)
  }

  @Test func includesToolsWhenModelSupportsThem() throws {
    let req = makeRequest(entries: [prompt("hi")], tools: [try toolDef("clock")])
    let built = try RequestBuilder.build(from: req, model: toolModel, strictCapabilities: true)
    #expect(built.request.tools?.count == 1)
    #expect(built.request.tools?.first?.functionTool?.function.name == "clock")
  }

  // MARK: - Structured output

  @Test func strictThrowsGuidedGenerationWhenUnsupported() throws {
    let schema = try emptyToolSchema()
    let req = makeRequest(entries: [prompt("plan")], schema: schema)
    let error = #expect(throws: LanguageModelError.self) {
      _ = try RequestBuilder.build(from: req, model: plainModel, strictCapabilities: true)
    }
    guard case .unsupportedCapability(let detail)? = error else {
      Issue.record("expected unsupportedCapability, got \(String(describing: error))")
      return
    }
    #expect(detail.capability == .guidedGeneration)
  }

  @Test func nonStrictOmitsSchemaWhenUnsupported() throws {
    let schema = try emptyToolSchema()
    let req = makeRequest(entries: [prompt("plan")], schema: schema)
    let built = try RequestBuilder.build(
      from: req,
      model: plainModel,
      strictCapabilities: false
    )
    #expect(built.request.responseFormat == nil)
    #expect(built.isStructured == true)  // request had schema even if dropped
  }

  // MARK: - Reasoning from framework context

  @Test func frameworkDeepReasoningMapsToHighEffort() throws {
    let req = makeRequest(
      entries: [prompt("think")],
      context: ContextOptions(reasoningLevel: .deep)
    )
    let built = try RequestBuilder.build(
      from: req,
      model: toolModel,
      fixedReasoning: nil,
      strictCapabilities: true
    )
    #expect(built.request.reasoning?.effort == .high)
  }

  @Test func fixedReasoningWinsOverFrameworkHint() throws {
    let req = makeRequest(
      entries: [prompt("think")],
      context: ContextOptions(reasoningLevel: .deep)
    )
    let built = try RequestBuilder.build(
      from: req,
      model: toolModel,
      fixedReasoning: .effort(.low),
      strictCapabilities: true
    )
    #expect(built.request.reasoning?.effort == .low)
  }

  // MARK: - Tool calls + tool output transcript mapping

  @Test func mapsToolCallsAndToolOutputToAssistantAndToolMessages() throws {
    let argsJSON = #"{"tz":"UTC"}"#
    let req = makeRequest(entries: [
      prompt("What time is it?"),
      try toolCallsEntry(id: "call_abc", toolName: "clock", argumentsJSON: argsJSON),
      toolOutputEntry(id: "call_abc", toolName: "clock", body: "12:00 UTC"),
    ])
    let built = try RequestBuilder.build(from: req, model: toolModel)

    let roles = built.request.messages.map(\.role)
    #expect(roles == [.user, .assistant, .tool])

    let assistant = built.request.messages[1]
    #expect(assistant.role == .assistant)
    #expect(assistant.toolCalls?.count == 1)
    #expect(assistant.toolCalls?.first?.id == "call_abc")
    #expect(assistant.toolCalls?.first?.function.name == "clock")
    // GeneratedContent may re-serialize JSON (spacing); assert semantic payload.
    let encodedArgs = assistant.toolCalls?.first?.function.arguments ?? ""
    #expect(encodedArgs.contains("tz"))
    #expect(encodedArgs.contains("UTC"))
    // Standalone toolCalls entry becomes an assistant message without content.
    #expect(assistant.content == nil)

    let toolMsg = built.request.messages[2]
    #expect(toolMsg.role == .tool)
    #expect(toolMsg.toolCallID == "call_abc")
    if case .text(let body)? = toolMsg.content {
      #expect(body == "12:00 UTC")
    } else {
      Issue.record("expected tool message text body")
    }
  }

  @Test func mergesToolCallsOntoPreviousAssistantResponse() throws {
    let req = makeRequest(entries: [
      prompt("run clock"),
      response("I'll check."),
      try toolCallsEntry(id: "c1", toolName: "clock", argumentsJSON: #"{}"#),
      toolOutputEntry(id: "c1", body: "ok"),
    ])
    let built = try RequestBuilder.build(from: req, model: toolModel)

    // user + assistant (with tool_calls merged) + tool — not a separate tool-call assistant
    let roles = built.request.messages.map(\.role)
    #expect(roles == [.user, .assistant, .tool])

    let assistant = built.request.messages[1]
    #expect(assistant.content?.textValue == "I'll check.")
    #expect(assistant.toolCalls?.first?.id == "c1")
    #expect(assistant.toolCalls?.first?.function.name == "clock")
  }

  // MARK: - Reasoning transcript attachment

  @Test func attachesReasoningToPreviousAssistantMessage() throws {
    let req = makeRequest(entries: [
      prompt("why?"),
      response("because"),
      reasoning("step-by-step thought"),
    ])
    let built = try RequestBuilder.build(from: req, model: toolModel)

    #expect(built.request.messages.map(\.role) == [.user, .assistant])
    let assistant = built.request.messages[1]
    #expect(assistant.content?.textValue == "because")
    #expect(assistant.reasoning == "step-by-step thought")
  }

  @Test func reasoningWithoutPriorAssistantCreatesAssistantShell() throws {
    let req = makeRequest(entries: [
      prompt("why?"),
      reasoning("orphan thought"),
    ])
    let built = try RequestBuilder.build(from: req, model: toolModel)

    #expect(built.request.messages.map(\.role) == [.user, .assistant])
    let assistant = built.request.messages[1]
    #expect(assistant.content?.textValue == "")
    #expect(assistant.reasoning == "orphan thought")
  }

  @Test func reasoningBeforeResponseSharesOneAssistantMessage() throws {
    let req = makeRequest(entries: [prompt("why?"), reasoning("thought"), response("answer"), prompt("next")])
    let messages = try RequestBuilder.build(from: req, model: toolModel).request.messages
    #expect(messages.map(\.role) == [.user, .assistant, .user])
    #expect(messages[1].content?.textValue == "answer")
    #expect(messages[1].reasoning == "thought")
  }

  // MARK: - toolChoice from GenerationOptions.toolCallingMode

  @Test func toolChoiceRequiredWhenModeRequired() throws {
    let opts = GenerationOptions(toolCallingMode: .required)
    let req = makeRequest(
      entries: [prompt("use tools")],
      tools: [try toolDef()],
      generationOptions: opts
    )
    let built = try RequestBuilder.build(from: req, model: toolModel, strictCapabilities: true)
    #expect(built.request.tools?.count == 1)
    #expect(built.request.toolChoice == .required)
  }

  @Test func toolChoiceNoneWhenModeDisallowed() throws {
    let opts = GenerationOptions(toolCallingMode: .disallowed)
    let req = makeRequest(
      entries: [prompt("no tools")],
      tools: [try toolDef()],
      generationOptions: opts
    )
    let built = try RequestBuilder.build(from: req, model: toolModel, strictCapabilities: true)
    #expect(built.request.tools?.count == 1)
    #expect(built.request.toolChoice == ToolChoice.disabled)
  }

  @Test func toolChoiceNilWhenModeAllowed() throws {
    let opts = GenerationOptions(toolCallingMode: .allowed)
    let req = makeRequest(
      entries: [prompt("maybe tools")],
      tools: [try toolDef()],
      generationOptions: opts
    )
    let built = try RequestBuilder.build(from: req, model: toolModel, strictCapabilities: true)
    #expect(built.request.tools?.count == 1)
    // `.allowed` maps to provider default (omit tool_choice).
    #expect(built.request.toolChoice == nil)
  }

  @Test func toolChoiceNilWhenNoToolsEvenIfModeRequired() throws {
    let opts = GenerationOptions(toolCallingMode: .required)
    let req = makeRequest(entries: [prompt("hi")], generationOptions: opts)
    let built = try RequestBuilder.build(from: req, model: toolModel)
    #expect(built.request.tools == nil)
    #expect(built.request.toolChoice == nil)
  }

  // MARK: - Structured schema when guidedGeneration supported

  @Test func guidedGenerationProducesJSONSchemaResponseFormat() throws {
    let schema = try emptyToolSchema()
    let req = makeRequest(
      entries: [prompt("plan")],
      schema: schema,
      context: ContextOptions(includeSchemaInPrompt: true)
    )
    let built = try RequestBuilder.build(from: req, model: toolModel, strictCapabilities: true)

    #expect(built.isStructured == true)
    guard case .jsonSchema(let name, let strict, let json)? = built.request.responseFormat else {
      Issue.record("expected json_schema response_format")
      return
    }
    #expect(name == "response")
    #expect(strict == true)
    if case .object(let obj) = json {
      #expect(obj["type"] == .string("object"))
    } else {
      Issue.record("expected object schema JSON")
    }

    // Default includeSchemaInPrompt inserts a system hint.
    #expect(built.request.messages.first?.role == .system)
    #expect(built.request.messages.first?.content?.textValue.contains("JSON") == true)
  }

  @Test func guidedGenerationCanOmitSchemaHintFromPrompt() throws {
    let schema = try emptyToolSchema()
    let req = makeRequest(
      entries: [prompt("plan")],
      schema: schema,
      context: ContextOptions(includeSchemaInPrompt: false)
    )
    let built = try RequestBuilder.build(from: req, model: toolModel, strictCapabilities: true)
    #expect(built.request.responseFormat != nil)
    // No system message when only a user prompt and schema hint disabled.
    #expect(built.request.messages.map(\.role) == [.user])
  }

  // MARK: - Sampling from GenerationOptions

  @Test func appliesTemperatureWhenModelSupportsSampling() throws {
    let opts = GenerationOptions(temperature: 0.7, maximumResponseTokens: 128)
    let req = makeRequest(entries: [prompt("hi")], generationOptions: opts)
    let built = try RequestBuilder.build(from: req, model: samplingModel)
    #expect(built.request.temperature == 0.7)
    #expect(built.request.maxTokens == 128)
  }

  @Test func greedySamplingForcesTemperatureZero() throws {
    let opts = GenerationOptions(samplingMode: .greedy, temperature: 0.9)
    let req = makeRequest(entries: [prompt("hi")], generationOptions: opts)
    let built = try RequestBuilder.build(from: req, model: samplingModel)
    #expect(built.request.temperature == 0)
  }

  @Test func omitsSamplingWhenModelLacksCapability() throws {
    let opts = GenerationOptions(temperature: 0.5)
    // plainModel has samplingParams: false (default)
    let req = makeRequest(entries: [prompt("hi")], generationOptions: opts)
    let built = try RequestBuilder.build(from: req, model: plainModel)
    #expect(built.request.temperature == nil)
  }

  // MARK: - Vision / image strip

  @Test func visionPromptEncodesImagePartsWhenSupported() throws {
    let req = makeRequest(entries: [imagePrompt("describe")])
    let built = try RequestBuilder.build(from: req, model: visionModel, strictCapabilities: true)

    guard case .parts(let parts)? = built.request.messages.last?.content else {
      Issue.record("expected multimodal parts for vision prompt")
      return
    }
    let hasImage = parts.contains {
      if case .imageURL(let url, _) = $0 {
        return url.hasPrefix("data:image/png;base64,")
      }
      return false
    }
    let hasText = parts.contains {
      if case .text(let t) = $0 { return t.contains("describe") }
      return false
    }
    #expect(hasImage)
    #expect(hasText)
  }

  @Test func strictThrowsWhenImagesOnNonVisionModel() throws {
    let req = makeRequest(entries: [imagePrompt()])
    let error = #expect(throws: LanguageModelError.self) {
      _ = try RequestBuilder.build(from: req, model: plainModel, strictCapabilities: true)
    }
    guard case .unsupportedCapability(let detail)? = error else {
      Issue.record("expected unsupportedCapability, got \(String(describing: error))")
      return
    }
    #expect(detail.capability == .vision)
  }

  @Test func softStripImagesOnNonVisionModel() throws {
    let req = makeRequest(entries: [imagePrompt("caption only")])
    let built = try RequestBuilder.build(
      from: req,
      model: plainModel,
      strictCapabilities: false
    )
    guard case .text(let text)? = built.request.messages.last?.content else {
      Issue.record("expected text-only content after soft image strip")
      return
    }
    #expect(text.contains("caption only"))
    #expect(!text.contains("data:image"))
  }
}
