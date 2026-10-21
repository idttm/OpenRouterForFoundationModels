import Foundation
import FoundationModels
import Testing

@testable import OpenRouterAPI
@testable import OpenRouterForFoundationModels

/// Non-blocking sink so unit tests never deadlock on channel back-pressure.
private actor RecordingSink: GenerationEventSink {
  private(set) var events: [TranslatedEvent] = []
  func emit(_ event: TranslatedEvent) async {
    events.append(event)
  }
}

@Suite struct EventTranslatorTests {
  private func chunkStream(_ payloads: [String]) -> AsyncThrowingStream<StreamChunk, Error> {
    AsyncThrowingStream { cont in
      let decoder = JSONDecoder()
      for p in payloads {
        do {
          cont.yield(try decoder.decode(StreamChunk.self, from: Data(p.utf8)))
        } catch {
          cont.finish(throwing: error)
          return
        }
      }
      cont.finish()
    }
  }

  private func run(_ payloads: [String], priorTurnCost: Double = 0) async throws -> [TranslatedEvent] {
    let sink = RecordingSink()
    let translator = EventTranslator(
      responseEntryID: "r1",
      toolCallsEntryID: "t1",
      reasoningEntryID: "z1",
      priorTurnCost: priorTurnCost
    )
    try await translator.translate(chunkStream(payloads), into: sink)
    return await sink.events
  }

  /// `(callID, name, fragment)` of every tool-argument event, in order.
  private func toolFragments(
    _ events: [TranslatedEvent]
  ) -> [(id: String, name: String, fragment: String)] {
    events.compactMap {
      if case .toolCallArguments(_, let id, let name, let fragment) = $0 { return (id, name, fragment) }
      return nil
    }
  }

  private func isResponseEvent(_ event: TranslatedEvent) -> Bool {
    switch event {
    case .responseText, .responseMetadata, .responseUsage: true
    default: false
    }
  }

  // MARK: - Basics

  @Test func emptyStreamEmitsNothing() async throws {
    #expect(try await run([]).isEmpty)
  }

  @Test func textStepPutsEntryMetadataAndUsageOnTheResponse() async throws {
    let events = try await run(
      [
        #"{"id":"gen-1","model":"org/m","choices":[{"delta":{"content":"Hel"}}]}"#,
        #"{"id":"gen-1","choices":[{"delta":{"content":"lo"},"finish_reason":"stop"}],"usage":{"prompt_tokens":2,"completion_tokens":3,"total_tokens":5,"cost":0.25,"is_byok":false,"prompt_tokens_details":{"cached_tokens":1,"cache_write_tokens":4},"completion_tokens_details":{"reasoning_tokens":2},"cost_details":{"upstream_inference_cost":0.5}}}"#,
      ],
      priorTurnCost: 0.5
    )

    let entry: [String: GeneratedContent] = [
      OpenRouterUsageMetadata.model: GeneratedContent("org/m"),
      OpenRouterUsageMetadata.generationID: GeneratedContent("gen-1"),
      OpenRouterUsageMetadata.cost: GeneratedContent(0.25),
      OpenRouterUsageMetadata.isBYOK: GeneratedContent(false),
    ]
    var usageMetadata = entry
    usageMetadata[OpenRouterUsageMetadata.turnCost] = GeneratedContent(0.75)
    usageMetadata[OpenRouterUsageMetadata.upstreamCost] = GeneratedContent(0.5)
    usageMetadata[OpenRouterUsageMetadata.cacheWriteTokens] = GeneratedContent(4)

    #expect(
      events == [
        .responseText(entryID: "r1", text: "Hel"),
        .responseText(entryID: "r1", text: "lo"),
        .responseMetadata(entryID: "r1", values: entry),
        .responseUsage(
          entryID: "r1",
          usage: StepUsage(
            inputTokens: 2,
            cachedInputTokens: 1,
            outputTokens: 3,
            reasoningTokens: 2,
            metadata: usageMetadata
          )
        ),
      ]
    )
  }

  @Test func usageSentMidStreamIsReportedOnceWithTheLastValue() async throws {
    let events = try await run([
      #"{"choices":[{"delta":{"content":"a"}}],"usage":{"prompt_tokens":1,"completion_tokens":1}}"#,
      #"{"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":9,"completion_tokens":4}}"#,
    ])
    let usages = events.compactMap { event -> StepUsage? in
      if case .responseUsage(_, let usage) = event { return usage }
      return nil
    }
    #expect(usages.count == 1)
    #expect(usages.first?.inputTokens == 9)
    #expect(usages.first?.outputTokens == 4)
    // No cost reported and nothing spent earlier in the turn: no turn total.
    #expect(usages.first?.metadata[OpenRouterUsageMetadata.turnCost] == nil)
  }

  // MARK: - Tool steps

  @Test func toolStepReportsOnTheToolCallsEntryAndCreatesNoResponse() async throws {
    let events = try await run(
      [
        #"{"id":"gen-2","model":"org/m","choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_a","type":"function","function":{"name":"clock","arguments":"{\"tz\":"}}]}}]}"#,
        #"{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\"UTC\"}"}}]},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":10,"completion_tokens":5,"total_tokens":15,"cost":0.125}}"#,
      ],
      priorTurnCost: 0.25
    )

    let entry: [String: GeneratedContent] = [
      OpenRouterUsageMetadata.model: GeneratedContent("org/m"),
      OpenRouterUsageMetadata.generationID: GeneratedContent("gen-2"),
      OpenRouterUsageMetadata.cost: GeneratedContent(0.125),
    ]
    var usageMetadata = entry
    usageMetadata[OpenRouterUsageMetadata.turnCost] = GeneratedContent(0.375)

    #expect(!events.contains(where: isResponseEvent))
    #expect(
      events == [
        .toolCallArguments(entryID: "t1", callID: "call_a", name: "clock", fragment: #"{"tz":"#),
        .toolCallArguments(entryID: "t1", callID: "call_a", name: "clock", fragment: #""UTC"}"#),
        .toolCallMetadata(entryID: "t1", callID: "call_a", name: "clock", values: entry),
        .toolCallsUsage(
          entryID: "t1",
          usage: StepUsage(
            inputTokens: 10,
            cachedInputTokens: 0,
            outputTokens: 5,
            reasoningTokens: 0,
            metadata: usageMetadata
          )
        ),
      ]
    )
  }

  @Test func toolCallIsAnnouncedOnceUnderItsRealIDWhenTheIDArrivesLate() async throws {
    let events = try await run([
      #"{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"name":"clock","arguments":"{\"tz\""}}]}}]}"#,
      #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_real","function":{"arguments":":\"UTC\""}}]}}]}"#,
      #"{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"}"}}]},"finish_reason":"tool_calls"}]}"#,
    ])
    let fragments = toolFragments(events)
    #expect(Set(fragments.map(\.id)) == ["call_real"])
    #expect(Set(fragments.map(\.name)) == ["clock"])
    #expect(fragments.map(\.fragment).joined() == #"{"tz":"UTC"}"#)
  }

  @Test func parallelToolCallsStayApartAndOnlyTheFirstCarriesStepMetadata() async throws {
    let events = try await run([
      #"{"id":"gen-3","choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_1","function":{"name":"weather","arguments":"{\"city\":"}},{"index":1,"id":"call_2","function":{"name":"clock","arguments":"{\"tz\":"}}]}}]}"#,
      #"{"choices":[{"delta":{"tool_calls":[{"index":1,"function":{"arguments":"\"CET\"}"}},{"index":0,"function":{"arguments":"\"Oslo\"}"}}]},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":3,"completion_tokens":2,"cost":0.5}}"#,
    ])
    let fragments = toolFragments(events)
    let first = fragments.filter { $0.id == "call_1" }
    let second = fragments.filter { $0.id == "call_2" }
    #expect(first.map(\.fragment).joined() == #"{"city":"Oslo"}"#)
    #expect(Set(first.map(\.name)) == ["weather"])
    #expect(second.map(\.fragment).joined() == #"{"tz":"CET"}"#)
    #expect(Set(second.map(\.name)) == ["clock"])
    #expect(Set(fragments.map(\.id)) == ["call_1", "call_2"])

    let metadataTargets = events.compactMap { event -> String? in
      if case .toolCallMetadata(_, let id, _, _) = event { return id }
      return nil
    }
    #expect(metadataTargets == ["call_1"])
  }

  @Test func toolCallWithoutAnIDRunsUnderOneLocalID() async throws {
    let events = try await run([
      #"{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"name":"clock","arguments":"{"}}]}}]}"#,
      #"{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"}"}}]},"finish_reason":"tool_calls"}]}"#,
    ])
    let fragments = toolFragments(events)
    let ids = Set(fragments.map(\.id))
    #expect(ids.count == 1)
    #expect(ids.first?.hasPrefix("call_0_") == true)
    #expect(fragments.map(\.fragment).joined() == "{}")
  }

  // MARK: - Reasoning

  @Test func reasoningDetailsAreMergedByIndexAndStoredTwiceNotPerDelta() async throws {
    let events = try await run([
      #"{"choices":[{"delta":{"reasoning_details":[{"type":"reasoning.text","text":"Let ","format":"anthropic-claude-v1","index":0}]}}]}"#,
      #"{"choices":[{"delta":{"reasoning_details":[{"type":"reasoning.text","text":"me think","index":0}]}}]}"#,
      #"{"choices":[{"delta":{"reasoning_details":[{"type":"reasoning.text","signature":"sig-1","index":0}]}}]}"#,
      #"{"choices":[{"delta":{"reasoning_details":[{"type":"reasoning.encrypted","data":"enc-a","id":"rs_1","index":1}]}}]}"#,
      #"{"choices":[{"delta":{"reasoning_details":[{"type":"reasoning.encrypted","data":"enc-b","id":null,"index":1}]}}]}"#,
      #"{"choices":[{"delta":{"content":"done"},"finish_reason":"stop"}]}"#,
    ])

    let texts = events.compactMap { event -> String? in
      if case .reasoningText(_, let text) = event { return text }
      return nil
    }
    #expect(texts == ["Let ", "me think"])

    var storedOffsets: [Int] = []
    var storedValues: [JSONValue?] = []
    for (offset, event) in events.enumerated() {
      guard case .reasoningMetadata(_, let values) = event else { continue }
      storedOffsets.append(offset)
      storedValues.append(
        values[EventTranslator.reasoningDetailsMetadataKey].flatMap { JSONValue.parsed($0.jsonString) }
      )
    }
    #expect(storedValues.count == 2)

    // The entry is created before the answer, so replay keeps the natural order.
    let answerOffset = try #require(events.firstIndex(of: .responseText(entryID: "r1", text: "done")))
    #expect(storedOffsets.first.map { $0 < answerOffset } == true)

    #expect(
      storedValues.first
        == JSONValue.parsed(
          #"[{"type":"reasoning.text","text":"Let ","format":"anthropic-claude-v1","index":0}]"#
        )
    )
    #expect(
      storedValues.last
        == JSONValue.parsed(
          #"[{"type":"reasoning.text","text":"Let me think","format":"anthropic-claude-v1","signature":"sig-1","index":0},{"type":"reasoning.encrypted","data":"enc-aenc-b","id":"rs_1","index":1}]"#
        )
    )
  }

  @Test func mergerKeepsFragmentsWithoutAnIndexAsTheirOwnBlocks() throws {
    var merger = ReasoningDetailsMerger()
    let a = try #require(JSONValue.parsed(#"{"type":"reasoning.encrypted","data":"one"}"#))
    let b = try #require(JSONValue.parsed(#"{"type":"reasoning.encrypted","data":"two"}"#))
    merger.append(a)
    merger.append(b)
    #expect(merger.blocks == [a, b])
    #expect(merger.fragmentCount == 2)
  }

  // MARK: - Errors

  @Test func contentFilterFinishThrowsAGuardrailViolation() async throws {
    let payloads = [
      #"{"choices":[{"delta":{"content":"x"},"finish_reason":"content_filter"}]}"#,
    ]
    let error = await #expect(throws: APIError.self) {
      _ = try await run(payloads)
    }
    #expect(error?.kind == .contentFilter)
    let mapped = error.map { ErrorMapper.map($0) } as? LanguageModelError
    guard case .guardrailViolation? = mapped else {
      Issue.record("content_filter must map to guardrailViolation, got \(String(describing: mapped))")
      return
    }
  }

  @Test func choiceErrorThrowsAPIError() async throws {
    let payloads = [
      #"{"choices":[{"error":{"message":"provider down","code":502}}]}"#,
    ]
    let error = await #expect(throws: APIError.self) {
      _ = try await run(payloads)
    }
    #expect(error?.message == "provider down")
    #expect(error?.code == "502")
  }
}
