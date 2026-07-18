import Foundation
import FoundationModels
import Testing

@testable import OpenRouterAPI
@testable import OpenRouterForFoundationModels

/// Non-blocking sink so unit tests never deadlock on channel back-pressure.
private actor RecordingSink: GenerationEventSink {
  private(set) var count = 0
  func send(_ event: LanguageModelExecutorGenerationChannel.Event) async {
    count += 1
  }
}

@Suite struct EventTranslatorTests {
  private func chunkStream(_ payloads: [String]) -> AsyncThrowingStream<StreamChunk, Error> {
    AsyncThrowingStream { cont in
      let decoder = JSONDecoder()
      for p in payloads {
        if let c = try? decoder.decode(StreamChunk.self, from: Data(p.utf8)) {
          cont.yield(c)
        }
      }
      cont.finish()
    }
  }

  @Test func emptyStreamCompletes() async throws {
    let sink = RecordingSink()
    try await EventTranslator().translate(chunkStream([]), into: sink)
    #expect(await sink.count == 0)
  }

  @Test func translatesContentMetadataAndUsage() async throws {
    let payloads = [
      #"{"id":"req-1","model":"org/m","choices":[{"delta":{"content":"Hel"}}]}"#,
      #"{"id":"req-1","choices":[{"delta":{"content":"lo"}}],"usage":{"prompt_tokens":2,"completion_tokens":3,"total_tokens":5,"cost":0.01}}"#,
    ]
    let sink = RecordingSink()
    try await EventTranslator(responseEntryID: "r1", toolCallsEntryID: "t1")
      .translate(chunkStream(payloads), into: sink)
    // model meta + request_id meta + 2 text + cost meta + usage
    #expect(await sink.count >= 3)
  }

  @Test func contentFilterFinishThrows() async throws {
    let payloads = [
      #"{"choices":[{"delta":{"content":"x"},"finish_reason":"content_filter"}]}"#,
    ]
    let sink = RecordingSink()
    await #expect(throws: APIError.self) {
      try await EventTranslator().translate(chunkStream(payloads), into: sink)
    }
  }

  @Test func choiceErrorThrowsAPIError() async throws {
    let payloads = [
      #"{"choices":[{"error":{"message":"provider down","code":502}}]}"#,
    ]
    let sink = RecordingSink()
    await #expect(throws: APIError.self) {
      try await EventTranslator().translate(chunkStream(payloads), into: sink)
    }
  }

  @Test func toolCallDeltasDoNotThrow() async throws {
    let payloads = [
      #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_1","function":{"name":"clock","arguments":"{"}}]}}]}"#,
      #"{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"}"}}]},"finish_reason":"tool_calls"}]}"#,
    ]
    let sink = RecordingSink()
    try await EventTranslator().translate(chunkStream(payloads), into: sink)
    #expect(await sink.count >= 1)
  }

  @Test func reasoningDeltaDoesNotThrow() async throws {
    let payloads = [
      #"{"choices":[{"delta":{"reasoning":"thinking…","content":"ok"}}]}"#,
    ]
    let sink = RecordingSink()
    try await EventTranslator().translate(chunkStream(payloads), into: sink)
    #expect(await sink.count >= 1)
  }

  @Test func reasoningDetailsObjectDoesNotThrow() async throws {
    let payloads = [
      #"{"choices":[{"delta":{"reasoning_details":[{"type":"reasoning.text","text":"step 1"}]}}]}"#,
    ]
    let sink = RecordingSink()
    try await EventTranslator().translate(chunkStream(payloads), into: sink)
    #expect(await sink.count >= 1)
  }
}
