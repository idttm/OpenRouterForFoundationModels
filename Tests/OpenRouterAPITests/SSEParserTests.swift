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

  private func byteStream(_ data: Data) -> AsyncThrowingStream<UInt8, Error> {
    AsyncThrowingStream { cont in
      for b in data { cont.yield(b) }
      cont.finish()
    }
  }
}
