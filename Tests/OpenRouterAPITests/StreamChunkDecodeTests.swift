import Foundation
import Testing

@testable import OpenRouterAPI

@Suite struct StreamChunkDecodeTests {
  @Test func decodesContentReasoningAndToolDeltas() throws {
    let json = """
      {
        "id": "gen-1",
        "model": "tencent/hy3:free",
        "choices": [
          {
            "index": 0,
            "delta": {
              "role": "assistant",
              "content": "Hi",
              "reasoning": "think",
              "tool_calls": [
                {
                  "index": 0,
                  "id": "call_1",
                  "type": "function",
                  "function": { "name": "search", "arguments": "{\\"q\\"" }
                }
              ]
            }
          }
        ]
      }
      """
    let chunk = try JSONDecoder().decode(StreamChunk.self, from: Data(json.utf8))
    #expect(chunk.id == "gen-1")
    #expect(chunk.model == "tencent/hy3:free")
    let delta = try #require(chunk.choices.first?.delta)
    #expect(delta.content == "Hi")
    #expect(delta.reasoning == "think")
    #expect(delta.toolCalls?.first?.function?.name == "search")
  }

  @Test func decodesUsageWithCostAndCachedTokens() throws {
    let json = """
      {
        "id": "gen-1",
        "choices": [],
        "usage": {
          "prompt_tokens": 12,
          "completion_tokens": 4,
          "total_tokens": 16,
          "cost": 0.0004,
          "is_byok": false,
          "prompt_tokens_details": { "cached_tokens": 3 },
          "completion_tokens_details": { "reasoning_tokens": 2 }
        }
      }
      """
    let chunk = try JSONDecoder().decode(StreamChunk.self, from: Data(json.utf8))
    #expect(chunk.usage?.promptTokens == 12)
    #expect(chunk.usage?.cost == 0.0004)
    #expect(chunk.usage?.promptTokensDetails?.cachedTokens == 3)
    #expect(chunk.usage?.completionTokensDetails?.reasoningTokens == 2)
  }

  @Test func decodesTopLevelErrorWithoutChoicesAndPreservesCode() throws {
    let symbolic = try JSONDecoder().decode(
      StreamChunk.self,
      from: Data(#"{"error":{"message":"provider down","code":"server_error"}}"#.utf8)
    )
    #expect(symbolic.choices.isEmpty)
    #expect(symbolic.error?.code == "server_error")
    #expect(symbolic.apiError?.kind == .api)
    #expect(symbolic.apiError?.statusCode == nil)

    let numeric = try JSONDecoder().decode(
      StreamChunk.self,
      from: Data(#"{"error":{"message":"rate limited","code":429}}"#.utf8)
    )
    #expect(numeric.error?.code == "429")
    #expect(numeric.apiError?.kind == .rateLimit)
    #expect(numeric.apiError?.statusCode == nil)
  }

  @Test func reportsChoiceErrorsAndBareErrorFinishReason() throws {
    let choiceError = try JSONDecoder().decode(
      StreamChunk.self,
      from: Data(
        #"{"choices":[{"delta":{}},{"error":{"message":"provider down","code":"provider_error"}}]}"#.utf8
      )
    )
    #expect(choiceError.choices[1].error?.symbolicCode == "provider_error")
    #expect(choiceError.apiError?.message == "provider down")

    let finishError = try JSONDecoder().decode(
      StreamChunk.self,
      from: Data(#"{"choices":[{"delta":{},"finish_reason":"error"}]}"#.utf8)
    )
    #expect(finishError.apiError?.statusCode == nil)
  }
}
