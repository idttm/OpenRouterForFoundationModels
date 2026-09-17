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
    strictCapabilities: Bool = true
  ) throws -> Built {
    var messages = try transcriptMessages(from: request.transcript)

    let tools = try resolveTools(
      request.enabledToolDefinitions,
      model: model,
      strict: strictCapabilities
    )
    let toolChoice = tools.isEmpty ? nil : toolChoice(for: request.generationOptions.toolCallingMode)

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
      tools: tools.isEmpty ? nil : tools,
      toolChoice: toolChoice,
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
        to: &req
      )
    }

    return Built(request: req, isStructured: isStructured)
  }

  // MARK: - Transcript → messages

  private static func transcriptMessages(from transcript: Transcript) throws -> [Message] {
    var messages: [Message] = []
    var systemParts: [String] = []

    for entry in transcript {
      switch entry {
      case .instructions(let i):
        let text = text(of: i.segments)
        if !text.isEmpty { systemParts.append(text) }

      case .prompt(let p):
        messages.append(
          Message(role: .user, content: try messageContent(from: p.segments))
        )

      case .response(let r):
        let content = text(of: r.segments)
        // Reasoning, response and tool-call entries can arrive in either order
        // within one assistant turn. Keep their context on the same message.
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
          messages.append(
            Message(role: .assistant, content: .text(""), toolCalls: toolCalls)
          )
        }

      case .toolOutput(let out):
        let body = text(of: out.segments)
        messages.append(.tool(id: out.id, content: body.isEmpty ? "" : body))

      @unknown default:
        break
      }
    }

    if !systemParts.isEmpty {
      messages.insert(.system(systemParts.joined(separator: "\n\n")), at: 0)
    }
    return messages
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
      throw OpenRouterError.unsupportedCapability(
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
      throw OpenRouterError.unsupportedCapability(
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
    to req: inout ChatCompletionRequest
  ) throws {
    guard model.capabilities.guidedGeneration else {
      if strict {
        throw LanguageModelError.unsupportedGenerationGuide(
          .init(
            schemaName: nil,
            debugDescription:
              "\(model.id) does not support structured output (response_format / json_schema)."
          )
        )
      }
      return
    }
    applyStructuredOutput(schema, includeInPrompt: includeInPrompt, to: &req)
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
    case .disallowed: return ToolChoice.none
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
