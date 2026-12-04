import Foundation
import FoundationModels
import OpenRouterAPI

/// Pure translation: framework generation request → OpenRouter chat completions body.
///
/// Segment/image helpers live in `RequestBuilder+Segments`; schema sanitization and
/// structured-output wiring live in `RequestBuilder+Schema`.
enum RequestBuilder {
  struct Built: Sendable {
    var request: ChatCompletionRequest
    /// `true` when the framework request carried a schema (even if soft-dropped).
    var isStructured: Bool
  }

  static func build(
    from request: LanguageModelExecutorGenerationRequest,
    model: OpenRouterModel,
    fallbackModels: [String] = [],
    provider: ProviderPreferences? = nil,
    fixedReasoning: OpenRouterReasoning? = nil,
    plugins: [OpenRouterPlugin] = [],
    strictCapabilities: Bool = true,
    options: OpenRouterRequestOptions = .default
  ) throws -> Built {
    var messages = try transcriptMessages(from: request.transcript, images: options.images)

    // Called once per request; a retry resends this body, so it reuses the decision.
    let step = stepDecision(for: request, policy: options.stepPolicy)

    let tools = try resolveTools(
      step.tools.filter(request.enabledToolDefinitions),
      model: model,
      strict: strictCapabilities
    )
    let toolChoice = step.toolChoice.wire(
      tools: tools,
      inherited: toolChoice(for: request.generationOptions.toolCallingMode)
    )

    messages = try applyVisionPolicy(
      messages,
      model: model,
      strict: strictCapabilities
    )

    let frameworkLevel = frameworkReasoning(from: request.contextOptions)
    let reasoning = try ReasoningPolicy.resolve(
      fixed: fixedReasoning,
      frameworkLevel: frameworkLevel,
      model: model,
      strict: strictCapabilities
    )

    var req = ChatCompletionRequest(
      model: model.id,
      messages: messages,
      stream: true,
      maxTokens: request.generationOptions.maximumResponseTokens,
      tools: tools.isEmpty ? nil : tools.map(OpenRouterTool.function),
      toolChoice: toolChoice,
      parallelToolCalls: tools.isEmpty ? nil : step.parallelToolCalls,
      models: modelsChain(primary: model.id, fallbacks: fallbackModels),
      provider: provider,
      plugins: plugins.isEmpty ? nil : plugins,
      reasoning: reasoning
    )

    try applySampling(request.generationOptions, to: &req, model: model)

    let isStructured = request.schema != nil
    if let schema = request.schema {
      try applySchemaCapability(
        schema,
        includeInPrompt: request.contextOptions.includeSchemaInPrompt ?? true,
        model: model,
        strict: strictCapabilities,
        options: options.structuredOutput,
        requestedName: OpenRouterRequestMetadata.string(
          OpenRouterRequestMetadata.responseFormatName,
          in: request.metadata
        ),
        to: &req
      )
    }

    // After the schema hint, which rewrites the system message.
    applyPromptCaching(options.promptCaching, modelID: model.id, to: &req)
    req.sessionID =
      OpenRouterRequestMetadata.string(OpenRouterRequestMetadata.sessionID, in: request.metadata)
      ?? options.sessionID.flatMap(nonBlank)

    // Last: after the schema hint and cache breakpoints, which mark the first
    // system message, so this one-off message never becomes a breakpoint.
    if let instruction = step.instruction.flatMap(nonBlank) {
      req.messages.append(.system(instruction))
    }

    return Built(request: req, isStructured: isStructured)
  }

  // MARK: - Step policy

  /// The policy's decision for this request, or ``OpenRouterStepDecision/default``.
  static func stepDecision(
    for request: LanguageModelExecutorGenerationRequest,
    policy: OpenRouterStepPolicy?
  ) -> OpenRouterStepDecision {
    guard let policy else { return .default }
    return policy.decision(
      for: OpenRouterStepContext(
        transcript: request.transcript,
        enabledTools: request.enabledToolDefinitions,
        metadata: request.metadata
      )
    )
  }

  // MARK: - Prompt caching

  /// Marks the system prompt and (optionally) the last user message with a
  /// `cache_control` breakpoint, for model families that need explicit ones.
  static func applyPromptCaching(
    _ caching: OpenRouterPromptCaching,
    modelID: String,
    to req: inout ChatCompletionRequest
  ) {
    guard caching.appliesTo(modelID: modelID) else { return }
    let breakpoint = caching.cacheControl
    if let system = req.messages.firstIndex(where: { $0.role == .system }) {
      req.messages[system].cacheControl = breakpoint
    }
    if caching.cachesLatestUserMessage,
      let user = req.messages.lastIndex(where: { $0.role == .user })
    {
      req.messages[user].cacheControl = breakpoint
    }
  }

  private static func nonBlank(_ value: String) -> String? {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  // MARK: - Transcript → messages

  private static func transcriptMessages(
    from transcript: Transcript,
    images: OpenRouterImageEncoding
  ) throws -> [Message] {
    var messages: [Message] = []
    var systemParts: [String] = []

    for entry in transcript {
      switch entry {
      case .instructions(let i):
        let text = text(of: i.segments)
        if !text.isEmpty { systemParts.append(text) }

      case .prompt(let p):
        messages.append(
          Message(
            role: .user,
            content: try messageContent(from: p.segments, images: images, entry: entry)
          )
        )

      case .response(let r):
        appendAssistantText(text(of: r.segments), to: &messages)

      case .reasoning(let r):
        let thought = text(of: r.segments, separator: "")
        // Only replay OpenRouter's own payload. Signatures from other model
        // executors have no universal mapping to provider-specific wire blocks.
        let details: [JSONValue]?
        if let stored = r.metadata[EventTranslator.reasoningDetailsMetadataKey],
          case .array(let values) = JSONValue.parsed(stored.jsonString) {
          details = values
        } else {
          details = nil
        }
        guard !thought.isEmpty || details?.isEmpty == false else { continue }
        if messages.last?.role != .assistant {
          messages.append(Message(role: .assistant, content: .text("")))
        }
        let last = messages.index(before: messages.endIndex)
        if !thought.isEmpty {
          messages[last].reasoning = (messages[last].reasoning ?? "") + thought
        }
        if let details {
          messages[last].reasoningDetails = (messages[last].reasoningDetails ?? []) + details
        }

      case .toolCalls(let calls):
        // `Transcript.ToolCall.id` is the provider's `tool_call_id`; the
        // framework hands it back unchanged as `Transcript.ToolOutput.id`.
        let toolCalls: [ToolCall] = calls.map {
          ToolCall(
            id: $0.id,
            function: FunctionCall(
              name: $0.toolName,
              arguments: $0.arguments.jsonString
            )
          )
        }
        if let last = messages.indices.last, messages[last].role == .assistant {
          messages[last].toolCalls = (messages[last].toolCalls ?? []) + toolCalls
        } else {
          messages.append(Message(role: .assistant, content: nil, toolCalls: toolCalls))
        }

      case .toolOutput(let out):
        let body = text(of: out.segments)
        messages.append(.tool(id: out.id, content: body.isEmpty ? "" : body))

      #if canImport(FoundationModels, _version: 2.1.14)
      // `Transcript.Entry.data` exists from the 27.2 SDKs (FoundationModels
      // 2.1.14); an older SDK compiles without this case.
      case .data:
        // A data entry is a value the model produced (`DataEntryRepresentable`),
        // so it stays in the assistant turn, in transcript order.
        if let text = try dataEntryText(entry), !text.isEmpty {
          appendAssistantText(text, to: &messages)
        }
      #endif

      @unknown default:
        // An entry kind this version does not know is never dropped silently:
        // sending the conversation without it would change what the model sees.
        throw ErrorMapper.unsupportedTranscriptContent(
          [entry],
          "The transcript holds an entry kind this package cannot send to OpenRouter."
        )
      }
    }

    messages = repairToolPairing(messages)

    if !systemParts.isEmpty {
      messages.insert(.system(systemParts.joined(separator: "\n\n")), at: 0)
    }
    return messages
  }

  /// Adds assistant text to the current assistant message, or starts one.
  ///
  /// Reasoning, response, data and tool-call entries can arrive in either
  /// order within one assistant turn. Keep their context on the same message.
  private static func appendAssistantText(_ content: String, to messages: inout [Message]) {
    if let last = messages.indices.last, messages[last].role == .assistant {
      let previous: String
      if case .text(let value) = messages[last].content {
        previous = value
      } else {
        previous = ""
      }
      messages[last].content = .text(
        [previous, content].filter { !$0.isEmpty }.joined(separator: "\n\n")
      )
    } else {
      messages.append(Message(role: .assistant, content: .text(content)))
    }
  }

  // MARK: - Tool call / result pairing

  /// Every assistant `tool_calls` entry must be answered by a `tool` message
  /// with the same `tool_call_id`, directly after it, and every `tool` message
  /// must answer a call of the assistant message directly before its run.
  /// Providers reject anything else with a 400.
  ///
  /// iOS 27 transcripts are editable, so a host that trims or rewrites history
  /// can leave either side alone. Repair drops the orphan side and never
  /// invents content:
  /// - a call without a result in the following run of `tool` messages is
  ///   dropped from `tool_calls` (an assistant left with no calls and no text
  ///   is dropped entirely);
  /// - a result whose id is not a call of the preceding assistant, or that
  ///   follows a non-assistant message, is dropped;
  /// - repeated ids keep their first occurrence.
  ///
  /// An assistant message that only carries tool calls is sent without
  /// `content` (OpenAI-compatible APIs make it optional with `tool_calls`).
  static func repairToolPairing(_ messages: [Message]) -> [Message] {
    var repaired: [Message] = []
    repaired.reserveCapacity(messages.count)
    var index = messages.startIndex

    while index < messages.endIndex {
      let message = messages[index]

      if message.role == .tool {
        // Not consumed by an assistant with calls just before it: orphan.
        index += 1
        continue
      }

      guard message.role == .assistant, let calls = message.toolCalls, !calls.isEmpty else {
        repaired.append(message)
        index += 1
        continue
      }

      var runEnd = index + 1
      while runEnd < messages.endIndex, messages[runEnd].role == .tool {
        runEnd += 1
      }
      let results = messages[(index + 1)..<runEnd]
      let answered = Set(results.compactMap(\.toolCallID))

      var keptCallIDs = Set<String>()
      let keptCalls = calls.filter { call in
        answered.contains(call.id) && keptCallIDs.insert(call.id).inserted
      }
      var usedResultIDs = Set<String>()
      let keptResults = results.filter { result in
        guard let id = result.toolCallID, keptCallIDs.contains(id) else { return false }
        return usedResultIDs.insert(id).inserted
      }

      var assistant = message
      if keptCalls.isEmpty {
        assistant.toolCalls = nil
        // Without calls an empty assistant turn says nothing; drop it.
        if let text = assistant.content?.textValue, !text.isEmpty {
          repaired.append(assistant)
        }
      } else {
        assistant.toolCalls = keptCalls
        if assistant.content?.textValue.isEmpty == true {
          assistant.content = nil
        }
        repaired.append(assistant)
        repaired.append(contentsOf: keptResults)
      }
      index = runEnd
    }
    return repaired
  }

  // MARK: - Capability gates

  private static func resolveTools(
    _ rawTools: [Transcript.ToolDefinition],
    model: OpenRouterModel,
    strict: Bool
  ) throws -> [ToolDefinition] {
    guard !rawTools.isEmpty else { return [] }
    if model.capabilities.toolCalling {
      return rawTools.map(toolDefinition)
    }
    if strict {
      throw ErrorMapper.unsupported(
        .toolCalling,
        "\(model.id) does not advertise tool calling; resolve a catalog model or disable tools."
      )
    }
    return []
  }

  /// Soft-drop or reject image parts based on catalog vision capability.
  private static func applyVisionPolicy(
    _ messages: [Message],
    model: OpenRouterModel,
    strict: Bool
  ) throws -> [Message] {
    let hasImages = messages.contains { message in
      guard case .parts(let parts)? = message.content else { return false }
      return parts.contains {
        if case .imageURL = $0 { return true }
        return false
      }
    }
    guard hasImages, !model.capabilities.vision else { return messages }

    if strict {
      throw ErrorMapper.unsupported(
        .vision,
        "\(model.id) does not advertise vision/image input."
      )
    }
    return messages.map { stripImages($0) }
  }

  private static func applySchemaCapability(
    _ schema: GenerationSchema,
    includeInPrompt: Bool,
    model: OpenRouterModel,
    strict: Bool,
    options: OpenRouterStructuredOutput,
    requestedName: String?,
    to req: inout ChatCompletionRequest
  ) throws {
    guard model.capabilities.guidedGeneration else {
      if strict {
        throw ErrorMapper.unsupported(
          .guidedGeneration,
          "\(model.id) does not support structured output (response_format / json_schema)."
        )
      }
      return
    }
    applyStructuredOutput(
      schema,
      includeInPrompt: includeInPrompt,
      options: options,
      requestedName: requestedName,
      to: &req
    )
  }

  private static func modelsChain(primary: String, fallbacks: [String]) -> [String]? {
    guard !fallbacks.isEmpty else { return nil }
    var chain = [primary]
    for id in fallbacks where id != primary {
      chain.append(id)
    }
    return chain
  }

  // MARK: - Tools / sampling / reasoning level

  private static func toolDefinition(_ def: Transcript.ToolDefinition) -> ToolDefinition {
    ToolDefinition(
      name: def.name,
      description: def.description,
      parameters: jsonSchema(from: def.parameters)
    )
  }

  private static func toolChoice(
    for mode: GenerationOptions.ToolCallingMode?
  ) -> ToolChoice? {
    guard let mode else { return nil }
    switch mode.kind {
    case .required: return .required
    case .disallowed: return ToolChoice.disabled
    case .allowed: return nil
    @unknown default: return nil
    }
  }

  private static func frameworkReasoning(
    from options: ContextOptions
  ) -> ReasoningPolicy.FrameworkReasoningLevel? {
    switch options.reasoningLevel {
    case .none: return ReasoningPolicy.FrameworkReasoningLevel.none
    case .light: return .light
    case .moderate: return .moderate
    case .deep: return .deep
    case .custom(let level): return .custom(level)
    @unknown default: return nil
    }
  }

  private static func applySampling(
    _ options: GenerationOptions,
    to req: inout ChatCompletionRequest,
    model: OpenRouterModel
  ) throws {
    guard model.capabilities.samplingParams else { return }
    req.temperature = options.temperature

    // Prefer `samplingMode` (current API); `sampling` is the deprecated alias.
    guard let mode = options.samplingMode else { return }
    switch mode.kind {
    case .greedy:
      req.temperature = 0
    case .randomTopK(let k, let seed):
      req.topK = k
      req.seed = try wireSeed(seed)
    case .randomProbabilityThreshold(let p, let seed):
      req.topP = p
      req.seed = try wireSeed(seed)
    @unknown default:
      break
    }
  }

  private static func wireSeed(_ seed: UInt64?) throws -> Int? {
    guard let seed else { return nil }
    guard let value = Int(exactly: seed) else {
      throw OpenRouterError.unsupportedCapability(
        "OpenRouter sampling seeds must fit in a signed 64-bit integer."
      )
    }
    return value
  }
}
