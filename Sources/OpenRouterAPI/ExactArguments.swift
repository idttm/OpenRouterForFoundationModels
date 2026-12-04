import Foundation

// MARK: - Object-valued tool-call arguments, numbers exact

/// One `tool_calls[]` entry read again for its `function.arguments` when the
/// provider sent them as JSON rather than as a string.
///
/// ``JSONValue`` reads every number as a `Double`, so an integer above 2^53
/// (`9007199254740993`) would reach the host as a different number. This
/// reader keeps each number's exact decimal value and writes the arguments
/// with sorted keys, like ``JSONValue``'s sorted text. It never throws: an
/// entry it cannot read gives `nil` (the call is then treated as not exact).
struct ExactToolCallArguments: Decodable {
  /// The arguments' JSON text with every number exact; `nil` when they are a
  /// string, absent or `null` (nothing to rewrite), or when a number cannot
  /// be written exactly.
  let exactText: String?

  private enum Keys: String, CodingKey { case function, arguments }

  init(from decoder: Decoder) {
    guard let entry = try? decoder.container(keyedBy: Keys.self),
      let function = try? entry.nestedContainer(keyedBy: Keys.self, forKey: .function),
      function.contains(.arguments),
      (try? function.decodeNil(forKey: .arguments)) != true,
      (try? function.decode(String.self, forKey: .arguments)) == nil,
      let value = try? function.decode(ExactJSON.self, forKey: .arguments)
    else {
      exactText = nil
      return
    }
    exactText = value.sortedText
  }
}

/// JSON whose numbers keep their exact text. Private to the argument decode:
/// the public ``JSONValue`` keeps its shape.
private indirect enum ExactJSON: Decodable {
  /// `null`, `true` or `false`.
  case literal(String)
  /// A number's exact text; `nil` when it cannot be written exactly.
  case number(String?)
  case string(String)
  case array([ExactJSON])
  case object([String: ExactJSON])

  init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if c.decodeNil() {
      self = .literal("null")
    } else if let flag = try? c.decode(Bool.self) {
      self = .literal(flag ? "true" : "false")
    } else if let double = try? c.decode(Double.self) {
      // `Double` first: it succeeds only for a number (a `Decimal` would also
      // read an object with Decimal's own coding keys).
      self = .number(Self.exactText(decimal: try? c.decode(Decimal.self), double: double))
    } else if let text = try? c.decode(String.self) {
      self = .string(text)
    } else if let values = try? c.decode([ExactJSON].self) {
      self = .array(values)
    } else if let fields = try? c.decode([String: ExactJSON].self) {
      self = .object(fields)
    } else {
      throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported JSON value")
    }
  }

  /// The largest integer magnitude a `Decimal` reads without rounding: its
  /// mantissa holds 38 digits in full.
  private static let exactIntegerLimit = Decimal(sign: .plus, exponent: 38, significand: 1)

  /// The number's text with its exact value, or `nil` when that cannot be
  /// shown: an integer of 10^38 or more (a `Decimal` would have rounded it
  /// silently), or one beyond 2^53 that only a `Double` could read.
  private static func exactText(decimal: Decimal?, double: Double) -> String? {
    if let decimal, decimal.isFinite {
      if decimal.isZero { return double.sign == .minus ? "-0" : "0" }
      var value = decimal
      var whole = Decimal()
      NSDecimalRound(&whole, &value, 0, .plain)
      if whole == decimal {
        guard decimal.magnitude < exactIntegerLimit else { return nil }
        return decimal.description
      }
      // A fraction: its decimal digits as read (up to 38 of them).
      return decimal.description
    }
    // Out of `Decimal`'s exponent range (1e200, 1e-200).
    guard double.isFinite else { return nil }
    if double == double.rounded() {
      guard abs(double) < 9_007_199_254_740_992 else { return nil }
      return String(Int64(double))
    }
    return JSONValue.number(double).jsonText
  }

  /// Compact JSON text, keys sorted exactly as ``JSONValue``'s sorted text
  /// sorts them; `nil` when a number is not exact.
  var sortedText: String? {
    // Numbers become unique placeholder strings, the sorted encoder writes
    // the structure, then each quoted placeholder is replaced by the number.
    let prefix = "orfm-number-" + UUID().uuidString + "-"
    var numbers: [String] = []
    guard let shape = placeholderValue(prefix: prefix, numbers: &numbers) else { return nil }
    var text = shape.sortedJSONText
    for (index, number) in numbers.enumerated() {
      let placeholder = "\"\(prefix)\(index)\""
      guard let range = text.range(of: placeholder) else { return nil }
      text.replaceSubrange(range, with: number)
    }
    return text
  }

  private func placeholderValue(prefix: String, numbers: inout [String]) -> JSONValue? {
    switch self {
    case .literal("true"): return .bool(true)
    case .literal("false"): return .bool(false)
    case .literal: return .null
    case .number(let text?):
      numbers.append(text)
      return .string(prefix + String(numbers.count - 1))
    case .number(nil):
      return nil
    case .string(let text):
      return .string(text)
    case .array(let values):
      var out: [JSONValue] = []
      for value in values {
        guard let element = value.placeholderValue(prefix: prefix, numbers: &numbers) else { return nil }
        out.append(element)
      }
      return .array(out)
    case .object(let fields):
      var out: [String: JSONValue] = [:]
      for (key, value) in fields {
        guard let element = value.placeholderValue(prefix: prefix, numbers: &numbers) else { return nil }
        out[key] = element
      }
      return .object(out)
    }
  }
}
