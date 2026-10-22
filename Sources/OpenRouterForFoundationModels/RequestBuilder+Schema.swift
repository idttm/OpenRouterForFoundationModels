import Foundation
import FoundationModels
import OpenRouterAPI

// MARK: - GenerationSchema → OpenRouter json_schema

extension RequestBuilder {
  /// Encode a framework schema and strip keys OpenRouter does not accept.
  ///
  /// The result keeps each object's `x-order` property order (written on the
  /// wire as the order of `properties`, never sent itself; see
  /// `JSONValue.orderedSchemaText`) and the generation guides JSON Schema can
  /// express.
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
    options: OpenRouterStructuredOutput = .default,
    requestedName: String? = nil,
    to req: inout ChatCompletionRequest
  ) {
    let json = jsonSchema(from: schema)
    let strict: Bool
    switch options.strictness {
    case .whenCompatible: strict = isStrictCompatible(json)
    case .never: strict = false
    }
    req.responseFormat = .jsonSchema(
      name: responseFormatName(requested: requestedName, options: options, schema: schema),
      strict: strict,
      schema: json
    )

    guard includeInPrompt else { return }

    let hint = "Respond with a single JSON object matching the required schema."
    if let first = req.messages.first, first.role == .system {
      let existing = first.content?.textValue ?? ""
      req.messages[0] = .system(existing.isEmpty ? hint : existing + "\n\n" + hint)
    } else {
      req.messages.insert(.system(hint), at: 0)
    }
  }

  // MARK: Name

  static let defaultResponseFormatName = "response"

  /// The request's name, else the configured one, sanitized to what
  /// `json_schema.name` accepts (`[A-Za-z0-9_-]`, at most 64 characters).
  static func responseFormatName(
    requested: String?,
    options: OpenRouterStructuredOutput,
    schema: GenerationSchema
  ) -> String {
    let raw: String
    if let requested {
      raw = requested
    } else {
      switch options.name {
      case .fixed(let name): raw = name
      case .schemaName: raw = schema.name
      }
    }
    return sanitizedName(raw)
  }

  static func sanitizedName(_ raw: String) -> String {
    let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
    let cleaned = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).map { allowed.contains($0) ? $0 : "_" })
    let name = String(cleaned.prefix(64))
    return name.allSatisfy({ $0 == "_" }) ? defaultResponseFormatName : name
  }

  // MARK: Strict mode

  /// Whether strict structured output accepts `schema`: the root is an
  /// object, every object lists all of its properties as required, and no
  /// `allOf` / `oneOf` appears (strict mode supports `anyOf` only).
  static func isStrictCompatible(_ schema: JSONValue) -> Bool {
    guard case .object(let root) = schema, root["type"] == .string("object") else { return false }
    return isStrictCompatibleNode(schema)
  }

  private static func isStrictCompatibleNode(_ value: JSONValue) -> Bool {
    switch value {
    case .array(let values):
      return values.allSatisfy(isStrictCompatibleNode)
    case .object(let node):
      if node["allOf"] != nil || node["oneOf"] != nil { return false }
      if case .object(let properties)? = node["properties"] {
        var required: Set<String> = []
        if case .array(let names)? = node["required"] {
          for case .string(let name) in names { required.insert(name) }
        }
        guard Set(properties.keys) == required else { return false }
        guard properties.values.allSatisfy(isStrictCompatibleNode) else { return false }
      }
      for key in ["items", "anyOf"] {
        if let nested = node[key], !isStrictCompatibleNode(nested) { return false }
      }
      for key in ["$defs", "definitions"] {
        if case .object(let definitions)? = node[key],
          !definitions.values.allSatisfy(isStrictCompatibleNode)
        {
          return false
        }
      }
      return true
    default:
      return true
    }
  }

  // MARK: Sanitize

  private static let allowedSchemaKeys: Set<String> = [
    "type", "properties", "required", "items", "enum", "const",
    "anyOf", "allOf", "oneOf", "$ref", "$defs", "definitions",
    "description", "format", "additionalProperties",
    // Generation guides: ranges, counts and patterns.
    "minimum", "maximum", "exclusiveMinimum", "exclusiveMaximum",
    "minItems", "maxItems", "pattern",
    // Property order (in memory only; the request writer drops it).
    JSONValue.propertyOrderKey,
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
        } else if key == JSONValue.propertyOrderKey {
          // Kept only as a list of names.
          guard case .array(let names) = v, names.allSatisfy({ if case .string = $0 { true } else { false } })
          else { continue }
          out[key] = v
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
