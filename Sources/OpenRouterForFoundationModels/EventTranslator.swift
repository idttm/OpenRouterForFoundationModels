import Foundation
import FoundationModels
import OpenRouterAPI
import Synchronization

// MARK: - Translated events

/// What the translator emits. One case per framework channel action it uses,
/// so tests can inspect events by value (the framework's `Event` is opaque).
enum TranslatedEvent: Sendable, Equatable {
  case responseText(entryID: String, text: String)
  case responseMetadata(entryID: String, values: [String: GeneratedContent])
  case responseUsage(entryID: String, usage: StepUsage)
  case reasoningText(entryID: String, text: String)
  case reasoningMetadata(entryID: String, values: [String: GeneratedContent])
  case toolCallArguments(entryID: String, callID: String, name: String, fragment: String)
  case toolCallMetadata(entryID: String, callID: String, name: String, values: [String: GeneratedContent])
  case toolCallsUsage(entryID: String, usage: StepUsage)

  /// The framework event this stands for.
  var channelEvent: LanguageModelExecutorGenerationChannel.Event {
    let tokens = EventTranslator.deltaTokenCount
    switch self {
    case .responseText(let entryID, let text):
      return .response(entryID: entryID, action: .appendText(text, tokenCount: tokens))
    case .responseMetadata(let entryID, let values):
      return .response(entryID: entryID, action: .updateMetadata(Self.convertible(values)))
    case .responseUsage(let entryID, let usage):
      return .response(
        entryID: entryID,
        action: .updateUsage(
          input: usage.channelInput,
          output: usage.channelOutput,
          metadata: Self.convertible(usage.metadata)
        )
      )
    case .reasoningText(let entryID, let text):
      return .reasoning(entryID: entryID, action: .appendText(text, tokenCount: tokens))
    case .reasoningMetadata(let entryID, let values):
      return .reasoning(entryID: entryID, action: .updateMetadata(Self.convertible(values)))
    case .toolCallArguments(let entryID, let callID, let name, let fragment):
      return .toolCalls(
        entryID: entryID,
        action: .toolCall(
          id: callID,
          name: name,
          action: .appendArguments(fragment, tokenCount: tokens)
        )
      )
    case .toolCallMetadata(let entryID, let callID, let name, let values):
      return .toolCalls(
        entryID: entryID,
        action: .toolCall(id: callID, name: name, action: .updateMetadata(Self.convertible(values)))
      )
    case .toolCallsUsage(let entryID, let usage):
      return .toolCalls(
        entryID: entryID,
        action: .updateUsage(
          input: usage.channelInput,
          output: usage.channelOutput,
          metadata: Self.convertible(usage.metadata)
        )
      )
    }
  }

  private static func convertible(
    _ values: [String: GeneratedContent]
  ) -> [String: any ConvertibleToGeneratedContent] {
    values.mapValues { $0 as any ConvertibleToGeneratedContent }
  }
}

/// Token counts and usage metadata of one model step.
struct StepUsage: Sendable, Equatable {
  var inputTokens: Int
  var cachedInputTokens: Int
  var outputTokens: Int
  var reasoningTokens: Int
  var metadata: [String: GeneratedContent]

  var channelInput: LanguageModelExecutorGenerationChannel.Usage.Input {
    .init(totalTokenCount: inputTokens, cachedTokenCount: cachedInputTokens)
  }

  var channelOutput: LanguageModelExecutorGenerationChannel.Usage.Output {
    .init(totalTokenCount: outputTokens, reasoningTokenCount: reasoningTokens)
  }
}

// MARK: - Generation event sink

/// Receives translated events without coupling translation to the framework channel type.
///
/// Production uses ``LanguageModelExecutorGenerationChannel`` (which back-pressures
/// without a concurrent reader). Unit tests inject a non-blocking recorder.
protocol GenerationEventSink: Sendable {
  func emit(_ event: TranslatedEvent) async
}

extension LanguageModelExecutorGenerationChannel: GenerationEventSink {
  func emit(_ event: TranslatedEvent) async {
    await send(event.channelEvent)
  }
}

/// Forwards events and remembers whether any reached the session, which is
/// what decides whether a failed attempt may be retried.
final class DeliveryTrackingSink<Base: GenerationEventSink>: GenerationEventSink {
  let base: Base
  private let flag = Mutex(false)

  init(base: Base) {
    self.base = base
  }

  /// Whether at least one event was forwarded.
  var delivered: Bool { flag.withLock { $0 } }

  func emit(_ event: TranslatedEvent) async {
    flag.withLock { $0 = true }
    await base.emit(event)
  }
}

// MARK: - Translator

/// Translates OpenAI-style SSE chunks into Foundation Models channel events.
///
/// Emit order across one stream (one model step):
/// 1. reasoning text, response text and tool-call arguments as they arrive;
///    a tool call is announced once both its id and name are known (earlier
///    argument fragments are buffered), so the framework sees exactly one call
///    per provider call;
/// 2. reasoning details: once when the first block arrives (so the reasoning
///    entry sits before the answer in the transcript) and once at the end with
///    the blocks merged by `index`;
/// 3. at the end, the step's entry metadata (model, generation id, cost) and
///    its usage, on the tool-calls entry for a tool step (no empty response
///    entry is created) or on the response entry otherwise.
///
/// Within a step the framework keeps only the last `updateUsage`, and across
/// steps it sums token counts, so usage is sent once, at the end.
struct EventTranslator: Sendable {
  let responseEntryID: String
  let toolCallsEntryID: String
  let reasoningEntryID: String
  /// Cost already spent by earlier tool rounds of the current turn.
  let priorTurnCost: Double

  /// Placeholder token count for streamed content deltas. Authoritative totals
  /// arrive via `updateUsage` when OpenRouter sends a usage object.
  static let deltaTokenCount = 1

  /// Ordered provider payloads, including opaque encrypted blocks and signatures.
  /// Stored on the native transcript so tool continuations can replay them.
  static let reasoningDetailsMetadataKey = "openrouter.reasoning_details"

  init(
    responseEntryID: String = UUID().uuidString,
    toolCallsEntryID: String = UUID().uuidString,
    reasoningEntryID: String = UUID().uuidString,
    priorTurnCost: Double = 0
  ) {
    self.responseEntryID = responseEntryID
    self.toolCallsEntryID = toolCallsEntryID
    self.reasoningEntryID = reasoningEntryID
    self.priorTurnCost = priorTurnCost
  }

  /// - Parameter attempt: Which HTTP attempt this stream is (1 unless the
  ///   executor retried); more than one is reported in the step's metadata.
  func translate(
    _ chunks: AsyncThrowingStream<StreamChunk, Error>,
    into sink: some GenerationEventSink,
    attempt: Int = 1
  ) async throws {
    var state = StepState()
    state.attempts = attempt

    for try await chunk in chunks {
      try Task.checkCancellation()
      try chunk.throwIfError()

      if state.model == nil, let model = chunk.model, !model.isEmpty { state.model = model }
      if state.generationID == nil, let id = chunk.id, !id.isEmpty { state.generationID = id }
      if let usage = chunk.usage { state.usage = usage }

      for choice in chunk.choices {
        try await process(choice, state: &state, sink: sink)
      }
    }

    await finish(&state, sink: sink)
  }

  // MARK: - Chunk pieces

  private func process(
    _ choice: StreamChunk.Choice,
    state: inout StepState,
    sink: some GenerationEventSink
  ) async throws {
    if choice.finishReason == "content_filter" {
      throw APIError(kind: .contentFilter, message: "Response stopped by content filter.")
    }

    guard let delta = choice.delta else { return }

    let details = delta.reasoningDetails ?? []
    let detailText = details.compactMap(Self.reasoningText).joined()
    // Providers may mirror the same text in both fields. Prefer the structured
    // display text while retaining every raw block for subsequent requests.
    let visibleReasoning = detailText.isEmpty ? (delta.reasoning ?? "") : detailText
    if !visibleReasoning.isEmpty {
      await sink.emit(.reasoningText(entryID: reasoningEntryID, text: visibleReasoning))
    }
    if !details.isEmpty {
      let wasEmpty = state.reasoning.isEmpty
      for detail in details { state.reasoning.append(detail) }
      if wasEmpty {
        // Create the reasoning entry now (before any answer text); the merged
        // blocks replace this value at the end of the step.
        let values = try state.reasoning.metadata()
        await sink.emit(.reasoningMetadata(entryID: reasoningEntryID, values: values))
        state.reasoningEmittedFragments = state.reasoning.fragmentCount
      }
    }

    if let content = delta.content, !content.isEmpty {
      await sink.emit(.responseText(entryID: responseEntryID, text: content))
    }

    for call in delta.toolCalls ?? [] {
      await accept(call, state: &state, sink: sink)
    }
  }

  private func accept(
    _ call: StreamChunk.DeltaToolCall,
    state: inout StepState,
    sink: some GenerationEventSink
  ) async {
    let index = call.index ?? 0
    if state.toolCalls[index] == nil { state.toolCallOrder.append(index) }
    var pending = state.toolCalls[index] ?? PendingToolCall(index: index)

    if !pending.announced, let id = call.id, !id.isEmpty { pending.id = id }
    if !pending.announced, let name = call.function?.name, !name.isEmpty {
      pending.name = PendingToolCall.merge(name: pending.name, with: name)
    }
    let fragment = call.function?.arguments ?? ""

    if pending.announced {
      if !fragment.isEmpty, let id = pending.id {
        await sink.emit(
          .toolCallArguments(
            entryID: toolCallsEntryID,
            callID: id,
            name: pending.name,
            fragment: fragment
          )
        )
      }
    } else {
      pending.buffered += fragment
      if let id = pending.id, !pending.name.isEmpty {
        await announce(&pending, id: id, sink: sink)
      }
    }
    state.toolCalls[index] = pending
  }

  private func announce(
    _ pending: inout PendingToolCall,
    id: String,
    sink: some GenerationEventSink
  ) async {
    await sink.emit(
      .toolCallArguments(
        entryID: toolCallsEntryID,
        callID: id,
        name: pending.name,
        fragment: pending.buffered
      )
    )
    pending.id = id
    pending.buffered = ""
    pending.announced = true
  }

  // MARK: - End of step

  private func finish(_ state: inout StepState, sink: some GenerationEventSink) async {
    // A call whose id never arrived still runs, under a local id that the
    // request builder replays verbatim as the matching `tool_call_id`.
    var calls: [(id: String, name: String)] = []
    for index in state.toolCallOrder {
      guard var pending = state.toolCalls[index] else { continue }
      if !pending.announced {
        let id = pending.id ?? "call_\(index)_\(UUID().uuidString.prefix(8).lowercased())"
        await announce(&pending, id: id, sink: sink)
        state.toolCalls[index] = pending
      }
      if let id = pending.id { calls.append((id, pending.name)) }
    }

    if !state.reasoning.isEmpty,
      state.reasoning.fragmentCount != state.reasoningEmittedFragments,
      let values = try? state.reasoning.metadata()
    {
      await sink.emit(.reasoningMetadata(entryID: reasoningEntryID, values: values))
    }

    let entryValues = entryMetadata(state)
    let usage = state.usage.map { stepUsage($0, state: state) }

    if let first = calls.first {
      if !entryValues.isEmpty {
        await sink.emit(
          .toolCallMetadata(
            entryID: toolCallsEntryID,
            callID: first.id,
            name: first.name,
            values: entryValues
          )
        )
      }
      if let usage {
        await sink.emit(.toolCallsUsage(entryID: toolCallsEntryID, usage: usage))
      }
    } else {
      if !entryValues.isEmpty {
        await sink.emit(.responseMetadata(entryID: responseEntryID, values: entryValues))
      }
      if let usage {
        await sink.emit(.responseUsage(entryID: responseEntryID, usage: usage))
      }
    }
  }

  /// Recorded on the step's transcript entry (what `totalCost(in:)` sums).
  private func entryMetadata(_ state: StepState) -> [String: GeneratedContent] {
    var values: [String: GeneratedContent] = [:]
    if let model = state.model {
      values[OpenRouterUsageMetadata.model] = GeneratedContent(model)
    }
    if let id = state.generationID {
      values[OpenRouterUsageMetadata.generationID] = GeneratedContent(id)
    }
    if let cost = state.usage?.cost {
      values[OpenRouterUsageMetadata.cost] = GeneratedContent(cost)
    }
    if let byok = state.usage?.isByok {
      values[OpenRouterUsageMetadata.isBYOK] = GeneratedContent(byok)
    }
    if state.attempts > 1 {
      values[OpenRouterUsageMetadata.attempts] = GeneratedContent(state.attempts)
    }
    return values
  }

  private func stepUsage(_ usage: StreamChunk.Usage, state: StepState) -> StepUsage {
    var metadata = entryMetadata(state)
    if usage.cost != nil || priorTurnCost > 0 {
      metadata[OpenRouterUsageMetadata.turnCost] = GeneratedContent(priorTurnCost + (usage.cost ?? 0))
    }
    if let upstream = usage.costDetails?.upstreamInferenceCost {
      metadata[OpenRouterUsageMetadata.upstreamCost] = GeneratedContent(upstream)
    }
    if let written = usage.promptTokensDetails?.cacheWriteTokens {
      metadata[OpenRouterUsageMetadata.cacheWriteTokens] = GeneratedContent(written)
    }
    return StepUsage(
      inputTokens: usage.promptTokens ?? 0,
      cachedInputTokens: usage.promptTokensDetails?.cachedTokens ?? 0,
      outputTokens: usage.completionTokens ?? 0,
      reasoningTokens: usage.completionTokensDetails?.reasoningTokens ?? 0,
      metadata: metadata
    )
  }

  private static func reasoningText(from detail: JSONValue) -> String? {
    guard case .object(let dict) = detail else { return nil }
    if case .string(let t) = dict["text"] { return t }
    if case .string(let t) = dict["summary"] { return t }
    return nil
  }
}

// MARK: - Step state

private struct StepState {
  var model: String?
  var generationID: String?
  var usage: StreamChunk.Usage?
  var toolCalls: [Int: PendingToolCall] = [:]
  var toolCallOrder: [Int] = []
  var reasoning = ReasoningDetailsMerger()
  var reasoningEmittedFragments = 0
  /// HTTP attempts this step took (retries before any content + 1).
  var attempts = 1
}

/// One provider tool call (keyed by its stream `index`) while it streams.
private struct PendingToolCall {
  let index: Int
  var id: String?
  var name = ""
  /// Argument fragments received before the call could be announced.
  var buffered = ""
  var announced = false

  init(index: Int) {
    self.index = index
  }

  /// Providers send the name whole once, repeat it, or (rarely) split it.
  static func merge(name current: String, with incoming: String) -> String {
    if current.isEmpty || incoming.hasPrefix(current) { return incoming }
    if current.hasSuffix(incoming) { return current }
    return current + incoming
  }
}

// MARK: - Reasoning details

/// Merges streamed `reasoning_details` fragments into whole blocks.
///
/// Fragments that share an `index` belong to one block: their `text`,
/// `summary`, `data` and `signature` strings are concatenated, other fields
/// take the latest non-null value. Blocks keep the order in which their first
/// fragment arrived. A fragment without an `index` (or not an object) is kept
/// as its own block, unchanged. Work is linear in the stream length.
struct ReasoningDetailsMerger: Sendable {
  private static let concatenatedKeys: Set<String> = ["text", "summary", "data", "signature"]

  private(set) var blocks: [JSONValue] = []
  private var positionByIndex: [Int: Int] = [:]
  /// Fragments absorbed so far.
  private(set) var fragmentCount = 0

  var isEmpty: Bool { blocks.isEmpty }

  mutating func append(_ fragment: JSONValue) {
    fragmentCount += 1
    guard case .object(let fields) = fragment,
      case .number(let rawIndex)? = fields["index"],
      let index = Int(exactly: rawIndex)
    else {
      blocks.append(fragment)
      return
    }
    guard let position = positionByIndex[index], case .object(var merged) = blocks[position] else {
      positionByIndex[index] = blocks.count
      blocks.append(fragment)
      return
    }
    for (key, value) in fields {
      switch (merged[key], value) {
      case (.string(let previous)?, .string(let piece)) where Self.concatenatedKeys.contains(key):
        merged[key] = .string(previous + piece)
      case (.some, .null):
        continue
      default:
        merged[key] = value
      }
    }
    blocks[position] = .object(merged)
  }

  /// The merged blocks as transcript metadata.
  func metadata() throws -> [String: GeneratedContent] {
    [
      EventTranslator.reasoningDetailsMetadataKey: try GeneratedContent(
        json: JSONValue.array(blocks).jsonText
      )
    ]
  }
}
