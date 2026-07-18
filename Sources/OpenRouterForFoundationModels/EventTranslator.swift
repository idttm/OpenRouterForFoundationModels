import Foundation
import FoundationModels
import OpenRouterAPI

// MARK: - Generation event sink

/// Receives generation events without coupling translation to the framework channel type.
///
/// Production uses ``LanguageModelExecutorGenerationChannel`` (which back-pressures
/// without a concurrent reader). Unit tests inject a non-blocking recorder.
protocol GenerationEventSink: Sendable {
  func send(_ event: LanguageModelExecutorGenerationChannel.Event) async
}

extension LanguageModelExecutorGenerationChannel: GenerationEventSink {}

// MARK: - Translator

/// Translates OpenAI-style SSE chunks into Foundation Models channel events.
///
/// Typical emit order across a stream:
/// 1. response metadata (`openrouter.model`, `openrouter.request_id`) once available
/// 2. intermediate `updateUsage` when a usage object appears mid-stream
/// 3. reasoning / text / tool_call deltas (as they arrive, interleaved)
/// 4. final usage (and optional `openrouter.cost` / `openrouter.is_byok` metadata)
struct EventTranslator: Sendable {
  let responseEntryID: String
  let toolCallsEntryID: String

  /// Placeholder token count for streamed content deltas. Authoritative totals
  /// arrive via `updateUsage` when OpenRouter sends a usage object.
  static let deltaTokenCount = 1

  init(
    responseEntryID: String = UUID().uuidString,
    toolCallsEntryID: String = UUID().uuidString
  ) {
    self.responseEntryID = responseEntryID
    self.toolCallsEntryID = toolCallsEntryID
  }

  func translate(
    _ chunks: AsyncThrowingStream<StreamChunk, Error>,
    into sink: some GenerationEventSink
  ) async throws {
    var didSendMetadata = false
    var toolCallState: [Int: ToolCallAccumulator] = [:]
    var reasoningEntryID = UUID().uuidString

    for try await chunk in chunks {
      try Task.checkCancellation()

      if !didSendMetadata {
        didSendMetadata = await sendMetadataIfNeeded(from: chunk, to: sink)
      }

      if let usage = chunk.usage {
        await sendUsage(usage, to: sink)
      }

      for choice in chunk.choices {
        try await processChoice(
          choice,
          toolCallState: &toolCallState,
          reasoningEntryID: reasoningEntryID,
          sink: sink
        )
      }

      // Start a fresh reasoning entry after a tool-calls finish so the next
      // assistant turn does not append into the previous reasoning segment.
      if chunk.choices.contains(where: { $0.finishReason == "tool_calls" }) {
        reasoningEntryID = UUID().uuidString
      }
    }
  }

  // MARK: - Chunk pieces

  /// Returns `true` once metadata has been emitted (or the chunk had none to send).
  private func sendMetadataIfNeeded(
    from chunk: StreamChunk,
    to sink: some GenerationEventSink
  ) async -> Bool {
    guard chunk.id != nil || chunk.model != nil else { return false }

    // Resolved model id after provider routing / fallbacks.
    if let model = chunk.model {
      await sink.send(
        .response(
          entryID: responseEntryID,
          action: .updateMetadata(["openrouter.model": model])
        )
      )
    }
    if let id = chunk.id {
      await sink.send(
        .response(
          entryID: responseEntryID,
          action: .updateMetadata(["openrouter.request_id": id])
        )
      )
    }
    return true
  }

  private func processChoice(
    _ choice: StreamChunk.Choice,
    toolCallState: inout [Int: ToolCallAccumulator],
    reasoningEntryID: String,
    sink: some GenerationEventSink
  ) async throws {
    if let err = choice.error, let message = err.message {
      throw APIError(kind: .api, message: message, statusCode: err.code)
    }

    if choice.finishReason == "content_filter" {
      throw APIError(
        kind: .invalidRequest,
        message: "Response stopped by content filter."
      )
    }

    guard let delta = choice.delta else { return }

    if let reasoning = delta.reasoning, !reasoning.isEmpty {
      await sink.send(
        .reasoning(
          entryID: reasoningEntryID,
          action: .appendText(reasoning, tokenCount: Self.deltaTokenCount)
        )
      )
    }

    // Some providers put structured pieces under reasoning_details instead of
    // the plain `reasoning` string field.
    if let details = delta.reasoningDetails {
      for detail in details {
        if let text = Self.reasoningText(from: detail), !text.isEmpty {
          await sink.send(
            .reasoning(
              entryID: reasoningEntryID,
              action: .appendText(text, tokenCount: Self.deltaTokenCount)
            )
          )
        }
      }
    }

    if let content = delta.content, !content.isEmpty {
      await sink.send(
        .response(
          entryID: responseEntryID,
          action: .appendText(content, tokenCount: Self.deltaTokenCount)
        )
      )
    }

    if let toolCalls = delta.toolCalls {
      for call in toolCalls {
        await emitToolCallDelta(call, state: &toolCallState, sink: sink)
      }
    }
  }

  private func emitToolCallDelta(
    _ call: StreamChunk.DeltaToolCall,
    state: inout [Int: ToolCallAccumulator],
    sink: some GenerationEventSink
  ) async {
    let index = call.index ?? 0
    var acc = state[index] ?? ToolCallAccumulator(
      id: call.id ?? "call_\(index)",
      name: call.function?.name ?? ""
    )
    if let id = call.id, !id.isEmpty { acc.id = id }
    if let name = call.function?.name, !name.isEmpty { acc.name = name }
    state[index] = acc

    let args = call.function?.arguments ?? ""
    await sink.send(
      .toolCalls(
        entryID: toolCallsEntryID,
        action: .toolCall(
          id: acc.id,
          name: acc.name,
          action: .appendArguments(args, tokenCount: Self.deltaTokenCount)
        )
      )
    )
  }

  private func sendUsage(
    _ usage: StreamChunk.Usage,
    to sink: some GenerationEventSink
  ) async {
    let cached = usage.promptTokensDetails?.cachedTokens ?? 0
    let prompt = usage.promptTokens ?? 0
    let completion = usage.completionTokens ?? 0
    let reasoning = usage.completionTokensDetails?.reasoningTokens ?? 0

    if let cost = usage.cost {
      await sink.send(
        .response(
          entryID: responseEntryID,
          action: .updateMetadata(["openrouter.cost": cost])
        )
      )
    }
    if let isByok = usage.isByok {
      await sink.send(
        .response(
          entryID: responseEntryID,
          action: .updateMetadata(["openrouter.is_byok": isByok])
        )
      )
    }

    await sink.send(
      .response(
        entryID: responseEntryID,
        action: .updateUsage(
          input: .init(totalTokenCount: prompt, cachedTokenCount: cached),
          output: .init(totalTokenCount: completion, reasoningTokenCount: reasoning)
        )
      )
    )
  }

  private static func reasoningText(from detail: JSONValue) -> String? {
    guard case .object(let dict) = detail else { return nil }
    if case .string(let t) = dict["text"] { return t }
    if case .string(let t) = dict["summary"] { return t }
    return nil
  }
}

// MARK: - Tool-call accumulation

/// Tracks id/name across fragmented tool-call deltas for a single index.
private struct ToolCallAccumulator: Sendable {
  var id: String
  var name: String
}
