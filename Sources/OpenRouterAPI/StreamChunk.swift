import Foundation

/// A single SSE payload for OpenAI-compatible streaming chat completions.
package struct StreamChunk: Sendable, Decodable {
  package var id: String?
  package var model: String?
  package var object: String?
  package var choices: [Choice]
  package var error: ErrorPayload?
  package var usage: Usage?

  /// Error envelope carried by a successful HTTP response. OpenRouter can
  /// send this before any choices or after valid content has already arrived.
  package struct ErrorPayload: Sendable, Decodable {
    package var message: String?
    /// Numeric and symbolic wire codes are retained as text so they cannot be
    /// mistaken for an HTTP status code.
    package var code: String?
    package var metadata: JSONValue?

    private enum CodingKeys: String, CodingKey {
      case message, code, metadata
    }

    package init(from decoder: Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      message = try container.decodeIfPresent(String.self, forKey: .message)
      metadata = try container.decodeIfPresent(JSONValue.self, forKey: .metadata)

      if container.contains(.code) {
        switch try container.decode(JSONValue.self, forKey: .code) {
        case .string(let value):
          code = value
        case .number(let value):
          guard let integer = Int(exactly: value) else {
            throw DecodingError.typeMismatch(
              String.self,
              .init(codingPath: decoder.codingPath, debugDescription: "Expected an integer error code")
            )
          }
          code = String(integer)
        case .null:
          code = nil
        default:
          throw DecodingError.typeMismatch(
            String.self,
            .init(codingPath: decoder.codingPath, debugDescription: "Expected a string or integer error code")
          )
        }
      } else {
        code = nil
      }
    }
  }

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
    /// Legacy choice errors may use symbolic codes even though older clients
    /// only modeled the numeric form.
    package var symbolicCode: String?
    package var message: String?

    private enum CodingKeys: String, CodingKey {
      case code, message
    }

    package init(from decoder: Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      message = try container.decodeIfPresent(String.self, forKey: .message)
      symbolicCode = nil

      if container.contains(.code) {
        switch try container.decode(JSONValue.self, forKey: .code) {
        case .number(let value):
          guard let integer = Int(exactly: value) else {
            throw DecodingError.typeMismatch(
              Int.self,
              .init(codingPath: decoder.codingPath, debugDescription: "Expected an integer error code")
            )
          }
          code = integer
        case .string(let value):
          if let numeric = Int(value) {
            code = numeric
          } else {
            code = nil
            symbolicCode = value
          }
        case .null:
          code = nil
        default:
          throw DecodingError.typeMismatch(
            Int.self,
            .init(codingPath: decoder.codingPath, debugDescription: "Expected a string or integer error code")
          )
        }
      } else {
        code = nil
      }
    }
  }

  private enum CodingKeys: String, CodingKey {
    case id, model, object, choices, error, usage
  }

  package init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    error = try container.decodeIfPresent(ErrorPayload.self, forKey: .error)

    // A valid top-level error is authoritative. Do not let unrelated
    // malformed choices or usage fields turn it into a skippable frame.
    if error != nil {
      id = nil
      model = nil
      object = nil
      choices = []
      usage = nil
      return
    }

    id = try container.decodeIfPresent(String.self, forKey: .id)
    model = try container.decodeIfPresent(String.self, forKey: .model)
    object = try container.decodeIfPresent(String.self, forKey: .object)
    usage = try container.decodeIfPresent(Usage.self, forKey: .usage)

    if let choices = try container.decodeIfPresent([Choice].self, forKey: .choices) {
      self.choices = choices
    } else {
      throw DecodingError.keyNotFound(
        CodingKeys.choices,
        .init(codingPath: decoder.codingPath, debugDescription: "Missing choices")
      )
    }
  }

  /// Returns the first decoded stream failure, including legacy choice errors
  /// in any choice and a bare `finish_reason: "error"` marker.
  package var apiError: APIError? {
    if let error {
      let message = error.message?.trimmingCharacters(in: .whitespacesAndNewlines)
      return APIError(
        message: message?.isEmpty == false ? message! : "OpenRouter reported a stream error.",
        code: error.code,
        metadata: error.metadata?.stringMap
      )
    }

    for choice in choices {
      if let error = choice.error {
        let message = error.message?.trimmingCharacters(in: .whitespacesAndNewlines)
        return APIError(
          message: message?.isEmpty == false ? message! : "OpenRouter reported a choice error.",
          code: error.symbolicCode ?? error.code.map(String.init)
        )
      }
    }

    if choices.contains(
      where: {
        $0.finishReason?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "error"
      }
    ) {
      return APIError(message: "OpenRouter terminated the stream with an error.")
    }
    return nil
  }

  /// Throws a decoded stream error so bridge consumers can fail before
  /// translating an error-bearing chunk into user-visible events.
  package func throwIfError() throws {
    if let apiError { throw apiError }
  }

  package struct Usage: Sendable, Hashable, Decodable {
    package var promptTokens: Int?
    package var completionTokens: Int?
    package var totalTokens: Int?
    package var cost: Double?
    package var isByok: Bool?
    package var promptTokensDetails: PromptTokensDetails?
    package var completionTokensDetails: CompletionTokensDetails?
    package var costDetails: CostDetails?

    private enum CodingKeys: String, CodingKey {
      case cost
      case promptTokens = "prompt_tokens"
      case completionTokens = "completion_tokens"
      case totalTokens = "total_tokens"
      case isByok = "is_byok"
      case promptTokensDetails = "prompt_tokens_details"
      case completionTokensDetails = "completion_tokens_details"
      case costDetails = "cost_details"
    }

    package struct PromptTokensDetails: Sendable, Hashable, Decodable {
      package var cachedTokens: Int?
      /// Tokens written to the provider's prompt cache on this request.
      package var cacheWriteTokens: Int?
      private enum CodingKeys: String, CodingKey {
        case cachedTokens = "cached_tokens"
        case cacheWriteTokens = "cache_write_tokens"
      }
    }

    package struct CostDetails: Sendable, Hashable, Decodable {
      /// What the upstream provider charged (BYOK requests bill this to the key owner).
      package var upstreamInferenceCost: Double?
      private enum CodingKeys: String, CodingKey {
        case upstreamInferenceCost = "upstream_inference_cost"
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
