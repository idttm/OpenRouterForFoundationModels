import Foundation

/// A single SSE payload for OpenAI-compatible streaming chat completions.
package struct StreamChunk: Sendable, Decodable {
  package var id: String?
  package var model: String?
  package var object: String?
  package var choices: [Choice]
  package var usage: Usage?

  package struct Choice: Sendable, Decodable {
    package var index: Int?
    package var delta: Delta?
    package var finishReason: String?
    package var nativeFinishReason: String?
    package var error: ChoiceError?

    private enum CodingKeys: String, CodingKey {
      case index, delta, error
      case finishReason = "finish_reason"
      case nativeFinishReason = "native_finish_reason"
    }
  }

  package struct Delta: Sendable, Decodable {
    package var role: String?
    package var content: String?
    package var reasoning: String?
    package var reasoningDetails: [JSONValue]?
    package var toolCalls: [DeltaToolCall]?

    private enum CodingKeys: String, CodingKey {
      case role, content, reasoning
      case reasoningDetails = "reasoning_details"
      case toolCalls = "tool_calls"
    }
  }

  package struct DeltaToolCall: Sendable, Decodable {
    package var index: Int?
    package var id: String?
    package var type: String?
    package var function: FunctionDelta?

    package struct FunctionDelta: Sendable, Decodable {
      package var name: String?
      package var arguments: String?
    }
  }

  package struct ChoiceError: Sendable, Decodable {
    package var code: Int?
    package var message: String?
  }

  package struct Usage: Sendable, Hashable, Decodable {
    package var promptTokens: Int?
    package var completionTokens: Int?
    package var totalTokens: Int?
    package var cost: Double?
    package var isByok: Bool?
    package var promptTokensDetails: PromptTokensDetails?
    package var completionTokensDetails: CompletionTokensDetails?

    private enum CodingKeys: String, CodingKey {
      case cost
      case promptTokens = "prompt_tokens"
      case completionTokens = "completion_tokens"
      case totalTokens = "total_tokens"
      case isByok = "is_byok"
      case promptTokensDetails = "prompt_tokens_details"
      case completionTokensDetails = "completion_tokens_details"
    }

    package struct PromptTokensDetails: Sendable, Hashable, Decodable {
      package var cachedTokens: Int?
      private enum CodingKeys: String, CodingKey {
        case cachedTokens = "cached_tokens"
      }
    }

    package struct CompletionTokensDetails: Sendable, Hashable, Decodable {
      package var reasoningTokens: Int?
      private enum CodingKeys: String, CodingKey {
        case reasoningTokens = "reasoning_tokens"
      }
    }
  }
}

/// Non-streaming chat completion response (same shape, `message` instead of `delta`).
package struct ChatCompletionResponse: Sendable, Decodable {
  package var id: String?
  package var model: String?
  package var choices: [Choice]
  package var usage: StreamChunk.Usage?

  package struct Choice: Sendable, Decodable {
    package var index: Int?
    package var message: Message?
    package var finishReason: String?
    private enum CodingKeys: String, CodingKey {
      case index, message
      case finishReason = "finish_reason"
    }
  }
}
