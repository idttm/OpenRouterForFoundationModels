import Foundation
import FoundationModels
import OpenRouterAPI

// MARK: - GenerationSchema → OpenRouter json_schema

extension RequestBuilder {
  /// Encode a framework schema and strip keys OpenRouter does not accept.
  static func jsonSchema(from schema: GenerationSchema) -> JSONValue {
    guard let value = JSONValue.encoded(schema) else {
      return .object(["type": .string("object")])
    }
    return sanitize(value)
  }

  /// Wire `response_format` and optionally inject a system-prompt schema hint.
  static func applyStructuredOutput(
    _ schema: GenerationSchema,
    includeInPrompt: Bool,
    to req: inout ChatCompletionRequest
  ) {
    let json = jsonSchema(from: schema)
    req.responseFormat = .jsonSchema(name: "response", strict: true, schema: json)

    guard includeInPrompt else { return }

    let hint = "Respond with a single JSON object matching the required schema."
    if let first = req.messages.first, first.role == .system {
      let existing = first.content?.textValue ?? ""
      req.messages[0] = .system(existing.isEmpty ? hint : existing + "\n\n" + hint)
    } else {
      req.messages.insert(.system(hint), at: 0)
    }
  }

  // MARK: Sanitize

  private static let allowedSchemaKeys: Set<String> = [
    "type", "properties", "required", "items", "enum", "const",
    "anyOf", "allOf", "oneOf", "$ref", "$defs", "definitions",
    "description", "format", "additionalProperties",
  ]

  /// Object-valued keys whose nested values are themselves schema maps.
  private static let mapValuedKeys: Set<String> = ["properties", "$defs", "definitions"]

  private static func sanitize(_ value: JSONValue) -> JSONValue {
    switch value {
    case .object(let dict):
      var out: [String: JSONValue] = [:]
      for (key, v) in dict where allowedSchemaKeys.contains(key) {
        if mapValuedKeys.contains(key), case .object(let nested) = v {
          out[key] = .object(nested.mapValues(sanitize))
        } else {
          out[key] = sanitize(v)
        }
      }
      // OpenRouter strict json_schema expects additionalProperties:false on objects.
      if out["type"] == .string("object"), out["additionalProperties"] == nil {
        out["additionalProperties"] = .bool(false)
      }
      return .object(out)
    case .array(let arr):
      return .array(arr.map(sanitize))
    default:
      return value
    }
  }
}
