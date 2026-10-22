import Foundation
import FoundationModels
import Testing

@testable import OpenRouterAPI
@_spi(Testing) @testable import OpenRouterForFoundationModels

/// Shared helpers for suites that drive a real `LanguageModelSession` through
/// the public transport hook (`OpenRouterLanguageModel(…, transport:)`), so the
/// framework itself builds `OpenRouterExecutor` from its configuration.
enum SessionFixture {
  struct Failure: Error, CustomStringConvertible {
    let description: String
  }

  /// A model with explicit (catalog-like) capabilities and a scripted transport.
  ///
  /// Retries are off unless `options` says otherwise: suites that assert how
  /// one failure is mapped script exactly one reply. `RetryTests` turns them on.
  static func model(
    id: String,
    transport: any OpenRouterHTTPTransport,
    guidedGeneration: Bool = false,
    reasoning: Bool = false,
    vision: Bool = false,
    options: OpenRouterRequestOptions = OpenRouterRequestOptions(retry: .disabled)
  ) -> OpenRouterLanguageModel {
    let model = OpenRouterModel(
      id: id,
      capabilities: .init(
        toolCalling: true,
        guidedGeneration: guidedGeneration,
        vision: vision,
        reasoning: reasoning
      ),
      reasoning: reasoning ? .init(supportedEfforts: [.high, .medium, .low]) : nil,
      isCatalogBacked: true
    )
    return OpenRouterLanguageModel(
      name: model,
      auth: .apiKey("fixture"),
      transport: transport,
      requestOptions: options
    )
  }

  /// The UTF-8 text of a recorded request body.
  static func text(_ body: Data) -> String {
    String(decoding: body, as: UTF8.self)
  }

  /// JSON-encodes a Swift string (quotes included) for hand-written chunks.
  static func json(_ value: String) -> String {
    let data = (try? JSONEncoder().encode(value)) ?? Data("\"\"".utf8)
    return String(decoding: data, as: UTF8.self)
  }

  /// A text answer streamed in `parts`, ending with a usage chunk.
  static func textReply(
    _ parts: [String],
    model: String = "fixture/model",
    usage: String = #"{"prompt_tokens":2,"completion_tokens":3,"total_tokens":5}"#
  ) -> ScriptedOpenRouterTransport.Reply {
    var payloads = parts.map {
      #"{"id":"fixture-response","model":\#(json(model)),"choices":[{"delta":{"content":\#(json($0))}}]}"#
    }
    payloads.append(
      #"{"id":"fixture-response","choices":[{"delta":{},"finish_reason":"stop"}],"usage":\#(usage)}"#
    )
    return .sse(payloads)
  }

  static func object(_ body: Data) throws -> [String: Any] {
    guard let object = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
      throw Failure(description: "request body is not a JSON object")
    }
    return object
  }

  static func messages(_ body: Data) throws -> [[String: Any]] {
    guard let messages = try object(body)["messages"] as? [[String: Any]] else {
      throw Failure(description: "request body has no messages array")
    }
    return messages
  }

  /// Re-reads a JSON fragment as `JSONValue` (order-insensitive comparison).
  static func jsonValue(_ any: Any) throws -> JSONValue {
    let data = try JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed])
    return try JSONDecoder().decode(JSONValue.self, from: data)
  }
}

@Generable
struct FixtureEchoArguments {
  var value: String
}

/// Returns its argument, so tool results are predictable.
struct FixtureEchoTool: Tool {
  let name = "fixture_echo"
  let description = "Returns the supplied fixture value."
  func call(arguments: FixtureEchoArguments) async throws -> String { arguments.value }
}
