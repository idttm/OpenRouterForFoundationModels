import Foundation
import Synchronization

// MARK: - Property order of JSON Schemas on the wire

/// Models generate an object's fields in the order its schema lists them, so a
/// "reasoning first, answer last" type only works when that order survives.
///
/// `JSONValue` objects are unordered and the request body is encoded with
/// sorted keys. Foundation Models records each object's property order in an
/// `x-order` array next to `properties`; the schema keeps that hint in memory
/// and this writer uses it: every `properties` map is written in `x-order`
/// order (properties it does not list follow, sorted), every other key is
/// sorted, and `x-order` itself is never sent.
extension JSONValue {
  /// The key Foundation Models uses for an object schema's property order.
  package static let propertyOrderKey = "x-order"

  /// Compact JSON text of a schema with each `properties` map in its declared
  /// order and the `x-order` hints left out.
  package var orderedSchemaText: String {
    var out = ""
    Self.writeSchema(self, into: &out)
    return out
  }

  /// The same schema without `x-order` hints, for encoders that cannot keep
  /// order (the property set is unchanged, only the hints are dropped).
  package var removingPropertyOrder: JSONValue {
    switch self {
    case .object(let dict):
      var out: [String: JSONValue] = [:]
      for (key, value) in dict {
        if key == Self.propertyOrderKey, case .array = value { continue }
        if key == "properties", case .object(let properties) = value {
          out[key] = .object(properties.mapValues(\.removingPropertyOrder))
        } else {
          out[key] = value.removingPropertyOrder
        }
      }
      return .object(out)
    case .array(let values):
      return .array(values.map(\.removingPropertyOrder))
    default:
      return self
    }
  }

  // MARK: Writer

  private static let leafEncoder = JSONEncoder()

  private static func writeSchema(_ value: JSONValue, into out: inout String) {
    switch value {
    case .null:
      out += "null"
    case .bool(let flag):
      out += flag ? "true" : "false"
    case .number(let number):
      out += numberText(number)
    case .string(let text):
      out += quoted(text)
    case .array(let values):
      out += "["
      for (index, element) in values.enumerated() {
        if index > 0 { out += "," }
        writeSchema(element, into: &out)
      }
      out += "]"
    case .object(let dict):
      let order = declaredOrder(in: dict)
      out += "{"
      var first = true
      for key in dict.keys.sorted() {
        guard let element = dict[key] else { continue }
        if key == propertyOrderKey, case .array = element { continue }
        if !first { out += "," }
        first = false
        out += quoted(key) + ":"
        if key == "properties", case .object(let properties) = element {
          writeProperties(properties, order: order, into: &out)
        } else {
          writeSchema(element, into: &out)
        }
      }
      out += "}"
    }
  }

  /// A `properties` map: declared names first, in order, then the rest sorted.
  /// Every member is written (a property may itself be named `x-order`).
  private static func writeProperties(
    _ properties: [String: JSONValue],
    order: [String],
    into out: inout String
  ) {
    var keys: [String] = []
    var seen: Set<String> = []
    for name in order where properties[name] != nil && seen.insert(name).inserted {
      keys.append(name)
    }
    keys += properties.keys.filter { !seen.contains($0) }.sorted()

    out += "{"
    for (index, key) in keys.enumerated() {
      guard let schema = properties[key] else { continue }
      if index > 0 { out += "," }
      out += quoted(key) + ":"
      writeSchema(schema, into: &out)
    }
    out += "}"
  }

  private static func declaredOrder(in dict: [String: JSONValue]) -> [String] {
    guard case .array(let names)? = dict[propertyOrderKey] else { return [] }
    return names.compactMap {
      if case .string(let name) = $0 { return name }
      return nil
    }
  }

  private static func quoted(_ text: String) -> String {
    guard let data = try? leafEncoder.encode(text),
      let encoded = String(data: data, encoding: .utf8)
    else { return "\"\"" }
    return encoded
  }

  private static func numberText(_ number: Double) -> String {
    guard number.isFinite else { return "null" }
    if number == number.rounded(), abs(number) < 9_007_199_254_740_992 {
      return String(Int64(number))
    }
    return "\(number)"
  }
}

// MARK: - Encoding schema fragments verbatim

/// Encodes a schema with its property order kept.
///
/// Inside ``RequestBodyEncoder`` the schema is written by
/// ``JSONValue/orderedSchemaText`` and spliced into the body verbatim. Under
/// any other encoder it falls back to the plain value without `x-order`.
package struct OrderedSchema: Encodable, Sendable {
  package let schema: JSONValue

  package init(_ schema: JSONValue) {
    self.schema = schema
  }

  package func encode(to encoder: Encoder) throws {
    if let collector = encoder.userInfo[RawJSONCollector.userInfoKey] as? RawJSONCollector {
      var container = encoder.singleValueContainer()
      try container.encode(collector.register(schema.orderedSchemaText))
    } else {
      try schema.removingPropertyOrder.encode(to: encoder)
    }
  }
}

/// Collects verbatim JSON fragments while a body is encoded. Each fragment is
/// encoded as a placeholder string carrying a per-body random token, which
/// ``RequestBodyEncoder`` then replaces with the fragment's text.
package final class RawJSONCollector: Sendable {
  package static let userInfoKey = CodingUserInfoKey(rawValue: "openrouter.raw-json-fragments")!

  private let prefix = "orfm-raw-" + UUID().uuidString + "-"
  private let fragments = Mutex<[(token: String, text: String)]>([])

  package init() {}

  /// Registers `text` and returns the placeholder to encode in its place.
  package func register(_ text: String) -> String {
    fragments.withLock { list in
      let token = prefix + String(list.count)
      list.append((token, text))
      return token
    }
  }

  package var registered: [(token: String, text: String)] {
    fragments.withLock { $0 }
  }
}

/// Encodes request bodies: sorted keys, with schema fragments spliced in
/// verbatim so their property order survives.
package enum RequestBodyEncoder {
  package static func encode(_ value: some Encodable) throws -> Data {
    let collector = RawJSONCollector()
    let encoder = JSONEncoder()
    // Stable keys for tests / caching; cost is small vs network.
    encoder.outputFormatting = [.sortedKeys]
    encoder.userInfo[RawJSONCollector.userInfoKey] = collector
    var data = try encoder.encode(value)
    for fragment in collector.registered {
      let placeholder = Data("\"\(fragment.token)\"".utf8)
      guard let range = data.range(of: placeholder) else {
        throw EncodingError.invalidValue(
          fragment.token,
          .init(codingPath: [], debugDescription: "A schema placeholder was not found in the encoded body.")
        )
      }
      data.replaceSubrange(range, with: Data(fragment.text.utf8))
    }
    return data
  }
}
