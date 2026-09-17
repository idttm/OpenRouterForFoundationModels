import Foundation
import Testing

@testable import OpenRouterAPI

@Suite struct SSEParserTests {
  @Test func parsesDataFramesAndIgnoresComments() async throws {
    let body = """
      : keep-alive

      data: {"id":"gen-1","choices":[{"delta":{"content":"Hi"}}],"model":"openai/gpt-4o"}

      data: {"id":"gen-1","choices":[{"delta":{"content":"!"}}],"usage":{"prompt_tokens":3,"completion_tokens":2,"total_tokens":5,"cost":0.001}}

      data: [DONE]

      """
    let stream = byteStream(Data(body.utf8))
    var chunks: [StreamChunk] = []
    for try await chunk in SSEParser.chunks(from: stream) {
      chunks.append(chunk)
    }
    #expect(chunks.count == 2)
    #expect(chunks[0].choices.first?.delta?.content == "Hi")
    #expect(chunks[1].usage?.promptTokens == 3)
    #expect(chunks[1].usage?.cost == 0.001)
  }

  @Test func multiLineDataPayloadsJoin() async throws {
    let simple = "data: {\"choices\":[{\"delta\":{\"content\":\"A\"}}]}\n\n"
    let stream = byteStream(Data(simple.utf8))
    var texts: [String] = []
    for try await chunk in SSEParser.chunks(from: stream) {
      if let c = chunk.choices.first?.delta?.content { texts.append(c) }
    }
    #expect(texts == ["A"])
  }

  @Test func emptyStreamThrows() async throws {
    let stream = byteStream(Data("data: [DONE]\n\n".utf8))
    do {
      for try await _ in SSEParser.chunks(from: stream) {}
      Issue.record("expected empty stream error")
    } catch let error as APIError {
      #expect(error.message.contains("without any decodable"))
    }
  }

  @Test func topLevelErrorAfterContentIsNotSwallowed() async throws {
    let body = """
      data: {"choices":[{"delta":{"content":"before"}}]}

      data: {"error":{"message":"Provider disconnected unexpectedly","code":"server_error"},"choices":[{"delta":{},"finish_reason":"error"}]}

      """
    var content: [String] = []
    do {
      for try await chunk in SSEParser.chunks(from: byteStream(Data(body.utf8))) {
        if let text = chunk.choices.first?.delta?.content { content.append(text) }
      }
      Issue.record("expected top-level stream error")
    } catch let error as APIError {
      #expect(content == ["before"])
      #expect(error.message == "Provider disconnected unexpectedly")
      #expect(error.code == "server_error")
      #expect(error.kind == .api)
      #expect(error.statusCode == nil)
    }
  }

  @Test func errorOnlyEnvelopeWithoutChoicesFailsImmediately() async throws {
    let body = "data: {\"error\":{\"message\":\"Provider failed\",\"code\":\"502\"}}\n\n"
    do {
      for try await _ in SSEParser.chunks(from: byteStream(Data(body.utf8))) {}
      Issue.record("expected error-only stream envelope to throw")
    } catch let error as APIError {
      #expect(error.message == "Provider failed")
      #expect(error.code == "502")
      #expect(error.statusCode == nil)
      #expect(error.kind == .api)
    }
  }

  @Test func findsLegacyChoiceErrorInAnyChoice() async throws {
    let body = """
      data: {"choices":[{"delta":{}},{"error":{"message":"second choice failed","code":"provider_error"}}]}

      """
    do {
      for try await _ in SSEParser.chunks(from: byteStream(Data(body.utf8))) {}
      Issue.record("expected legacy choice error to throw")
    } catch let error as APIError {
      #expect(error.message == "second choice failed")
      #expect(error.code == "provider_error")
      #expect(error.kind == .api)
    }
  }

  @Test func bareErrorFinishReasonFailsClosed() async throws {
    let body = "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"error\"}]}\n\n"
    do {
      for try await _ in SSEParser.chunks(from: byteStream(Data(body.utf8))) {}
      Issue.record("expected error finish reason to throw")
    } catch let error as APIError {
      #expect(error.message.contains("terminated the stream"))
      #expect(error.statusCode == nil)
    }
  }

  @Test func doneStopsBeforeTrailingPayloads() async throws {
    let body = """
      data: {"choices":[{"delta":{"content":"before"}}]}

      data: [DONE]

      data: {"choices":[{"delta":{"content":"after"}}]}

      """
    var content: [String] = []
    for try await chunk in SSEParser.chunks(from: byteStream(Data(body.utf8))) {
      if let text = chunk.choices.first?.delta?.content { content.append(text) }
    }
    #expect(content == ["before"])
  }

  @Test func doneCancelsAnOpenUpstreamWithoutWaitingForEOF() async throws {
    let input = AsyncThrowingStream<UInt8, Error>.makeStream()
    let terminationSignal = AsyncStream<Bool>.makeStream()
    input.continuation.onTermination = { termination in
      if case .cancelled = termination {
        terminationSignal.continuation.yield(true)
      } else {
        terminationSignal.continuation.yield(false)
      }
      terminationSignal.continuation.finish()
    }
    for byte in "data: first\n\ndata: [DONE]\n\n".utf8 {
      input.continuation.yield(byte)
    }
    // Keep the upstream open; a bounded watchdog prevents a broken parser
    // hanging the suite. Successful termination must come from the consumer.
    let watchdog = Task {
      try await Task.sleep(for: .seconds(2))
      input.continuation.finish(throwing: URLError(.timedOut))
    }
    defer {
      watchdog.cancel()
      input.continuation.finish()
    }
    var received: [String] = []
    for try await payload in SSEParser.payloads(from: input.stream) {
      received.append(payload)
    }
    #expect(received == ["first"])
    var signals: [Bool] = []
    for await wasCancelled in terminationSignal.stream {
      signals.append(wasCancelled)
    }
    #expect(signals == [true])
  }

  private func byteStream(_ data: Data) -> AsyncThrowingStream<UInt8, Error> {
    AsyncThrowingStream { cont in
      for b in data { cont.yield(b) }
      cont.finish()
    }
  }
}
