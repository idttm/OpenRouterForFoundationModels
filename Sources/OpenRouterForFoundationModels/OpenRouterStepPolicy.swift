import Foundation
import FoundationModels
import OpenRouterAPI

// MARK: - Policy

/// Shapes each model request of a turn: which tools it offers, whether the
/// model must, may or must not call one, `parallel_tool_calls`, and a one-off
/// instruction.
///
/// Foundation Models sends one request per model step (each tool round and
/// the answer) with the same tools and `GenerationOptions`. A policy decides
/// per step instead:
///
/// ```swift
/// let policy = OpenRouterStepPolicy { step in
///   // Past six steps: ask for the answer, with no tools.
///   if step.stepIndex >= 6 { return OpenRouterStepDecision(tools: .none) }
///   // After a read: only the read tools stay on offer.
///   if step.toolCalls.contains(where: { $0.name.hasPrefix("read_") }) {
///     return OpenRouterStepDecision(
///       tools: .only(step.enabledToolNames.filter { $0.hasPrefix("read_") })
///     )
///   }
///   return .default
/// }
/// let model = OpenRouterLanguageModel(
///   name: "openai/gpt-5-mini",
///   auth: auth,
///   requestOptions: .init(stepPolicy: policy)
/// )
/// ```
///
/// The executor calls the policy once per request it builds, before sending;
/// a retry of that request reuses the decision. It runs synchronously on the
/// executor's task, so keep it cheap and free of I/O.
///
/// Create ONE policy and reuse it. It is part of ``OpenRouterRequestOptions``
/// and so of the executor configuration, and two policies are equal only when
/// they were created by the same `init`: a new policy per turn means a new
/// executor per turn. Keep per-conversation or per-turn state in your own
/// store and key it by a metadata value you pass with each `respond` /
/// `streamResponse` call; the policy reads it from
/// ``OpenRouterStepContext/metadata`` on every step of that turn:
///
/// ```swift
/// let turns = TurnStore()  // your own Sendable store
/// let policy = OpenRouterStepPolicy { step in
///   guard let key = step.metadata["myapp.turn"], turns.answerNow(key) else { return .default }
///   return OpenRouterStepDecision(tools: .none)
/// }
/// // One model value (and executor) for every turn:
/// try await session.respond(to: prompt, metadata: ["myapp.turn": turnID])
/// ```
public struct OpenRouterStepPolicy: Hashable, Sendable {
  private let identity: UUID
  private let decide: @Sendable (OpenRouterStepContext) -> OpenRouterStepDecision

  /// - Parameter decide: Returns the decision for one request.
  ///   ``OpenRouterStepDecision/default`` changes nothing.
  public init(_ decide: @escaping @Sendable (OpenRouterStepContext) -> OpenRouterStepDecision) {
    self.identity = UUID()
    self.decide = decide
  }

  /// The decision for the request described by `context`.
  public func decision(for context: OpenRouterStepContext) -> OpenRouterStepDecision {
    decide(context)
  }

  public static func == (lhs: OpenRouterStepPolicy, rhs: OpenRouterStepPolicy) -> Bool {
    lhs.identity == rhs.identity
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(identity)
  }
}

// MARK: - Context

/// What a step policy sees about the request being built: its place in the
/// turn and the tools called so far. Names only; never arguments or outputs.
public struct OpenRouterStepContext: Hashable, Sendable {
  /// One tool call of this turn.
  public struct ToolCall: Hashable, Sendable {
    /// The tool's name.
    public var name: String
    /// Whether the transcript holds this call's output.
    public var hasOutput: Bool
    /// The ``OpenRouterStepContext/stepIndex`` of the model response that
    /// made the call.
    public var stepIndex: Int

    public init(name: String, hasOutput: Bool, stepIndex: Int) {
      self.name = name
      self.hasOutput = hasOutput
      self.stepIndex = stepIndex
    }
  }

  /// `0` for the first model request after the transcript's latest prompt;
  /// one more for every model response since (a tool round is one response,
  /// however many calls it made). Counted from the start of the transcript
  /// when it holds no prompt.
  public var stepIndex: Int
  /// The names of the request's enabled tools, in order.
  public var enabledToolNames: [String]
  /// The tool calls since the latest prompt, in transcript order.
  public var toolCalls: [ToolCall]
  /// The request's metadata entries whose values are strings (the
  /// `metadata:` of `respond` / `streamResponse`, the same values
  /// ``OpenRouterRequestMetadata`` keys are read from); other values are left
  /// out. Every step of one turn carries the same metadata, so a key passed
  /// here can select per-turn state for one long-lived policy.
  public var metadata: [String: String]

  public init(
    stepIndex: Int,
    enabledToolNames: [String],
    toolCalls: [ToolCall],
    metadata: [String: String] = [:]
  ) {
    self.stepIndex = stepIndex
    self.enabledToolNames = enabledToolNames
    self.toolCalls = toolCalls
    self.metadata = metadata
  }
}

// MARK: - Decision

/// How one request differs from what Foundation Models asked for.
/// ``default`` changes nothing.
public struct OpenRouterStepDecision: Hashable, Sendable {
  /// The tools this request offers. A policy never adds a tool the request
  /// did not enable.
  public enum Tools: Hashable, Sendable {
    /// Every enabled tool.
    case all
    /// The enabled tools with these names, in the request's order. Names
    /// that are not enabled are ignored.
    case only([String])
    /// No tools: the request sends neither `tools` nor `tool_choice`, and the
    /// model answers in text.
    case none
  }

  /// The `tool_choice` this request sends. Only sent with tools: with no
  /// tools left the request sends no `tool_choice`, whatever is chosen here.
  public enum ToolChoice: Hashable, Sendable {
    /// As without a policy: from `GenerationOptions.toolCallingMode`
    /// (`.required` → `"required"`, `.disallowed` → `"none"`, otherwise not
    /// sent).
    case fromGenerationOptions
    /// `"auto"`: the model decides.
    case auto
    /// `"required"`: the model must call a tool.
    case required
    /// `"none"`: the tools are described but the model must not call one.
    case none
    /// The model must call this tool. When the request does not send a tool
    /// of this name, no `tool_choice` is sent (never an error).
    case function(String)
  }

  /// Default ``Tools/all``.
  public var tools: Tools
  /// Default ``ToolChoice/fromGenerationOptions``.
  public var toolChoice: ToolChoice
  /// `parallel_tool_calls`, sent only when set and the request sends tools.
  /// Default `nil` (the provider's default).
  public var parallelToolCalls: Bool?
  /// Sent for this request only, as a final system message after the
  /// transcript's messages; never stored in the transcript, so the next
  /// request does not repeat it. Blank or `nil` sends nothing.
  public var instruction: String?

  public init(
    tools: Tools = .all,
    toolChoice: ToolChoice = .fromGenerationOptions,
    parallelToolCalls: Bool? = nil,
    instruction: String? = nil
  ) {
    self.tools = tools
    self.toolChoice = toolChoice
    self.parallelToolCalls = parallelToolCalls
    self.instruction = instruction
  }

  /// No change: the request is built as without a policy.
  public static let `default` = OpenRouterStepDecision()
}

// MARK: - Building

extension OpenRouterStepContext {
  /// The context for a request with `transcript`, `enabledTools` and `metadata`.
  ///
  /// A model response is a run of consecutive response, reasoning and
  /// tool-call entries; a tool output or any other entry ends it.
  init(
    transcript: Transcript,
    enabledTools: [Transcript.ToolDefinition],
    metadata: [String: GeneratedContent] = [:]
  ) {
    let entries = Array(transcript)
    let start =
      entries.lastIndex { entry in
        if case .prompt = entry { return true }
        return false
      }.map { $0 + 1 } ?? entries.startIndex
    let turn = entries[start...]

    var answered = Set<String>()
    for entry in turn {
      if case .toolOutput(let output) = entry { answered.insert(output.id) }
    }

    var responses = 0
    var inResponse = false
    var calls: [ToolCall] = []
    for entry in turn {
      switch entry {
      case .response, .reasoning:
        if !inResponse {
          responses += 1
          inResponse = true
        }
      case .toolCalls(let batch):
        if !inResponse {
          responses += 1
          inResponse = true
        }
        for call in batch {
          calls.append(
            ToolCall(
              name: call.toolName,
              hasOutput: answered.contains(call.id),
              stepIndex: responses - 1
            )
          )
        }
      default:
        inResponse = false
      }
    }

    self.init(
      stepIndex: responses,
      enabledToolNames: enabledTools.map(\.name),
      toolCalls: calls,
      metadata: OpenRouterRequestMetadata.strings(in: metadata)
    )
  }
}

extension OpenRouterStepDecision.Tools {
  /// The enabled tools this choice keeps, in their enabled order.
  func filter(_ enabled: [Transcript.ToolDefinition]) -> [Transcript.ToolDefinition] {
    switch self {
    case .all:
      return enabled
    case .only(let names):
      let kept = Set(names)
      return enabled.filter { kept.contains($0.name) }
    case .none:
      return []
    }
  }
}

extension OpenRouterStepDecision.ToolChoice {
  /// The wire `tool_choice` for a request that sends `tools`; `inherited` is
  /// what `GenerationOptions` asks for. `nil` sends none: no tools, or a
  /// `.function` naming a tool that is not sent.
  func wire(
    tools: [ToolDefinition],
    inherited: OpenRouterAPI.ToolChoice?
  ) -> OpenRouterAPI.ToolChoice? {
    guard !tools.isEmpty else { return nil }
    switch self {
    case .fromGenerationOptions:
      return inherited
    case .auto:
      return .auto
    case .required:
      return .required
    case .none:
      return OpenRouterAPI.ToolChoice.disabled
    case .function(let name):
      return tools.contains { $0.function.name == name } ? .function(name: name) : nil
    }
  }
}
