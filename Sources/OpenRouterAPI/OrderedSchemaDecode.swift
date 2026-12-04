import Foundation

// MARK: - Reading a schema's property order back from bytes

/// The key order of every JSON object in a document, as written.
///
/// `JSONDecoder` hands objects over as unordered dictionaries, so a schema
/// decoded from a request body loses the order its `properties` were written
/// in. This scanner reads only the structure (keys and nesting) of bytes the
/// decoder has already accepted, so ``JSONValue/withPropertyOrder(from:)`` can
/// put that order back as `x-order` hints.
indirect enum JSONKeyOrder: Sendable {
  case object([(key: String, value: JSONKeyOrder)])
  case array([JSONKeyOrder])
  case scalar

  /// The member `key` of an object (the first, when a key repeats).
  subscript(key: String) -> JSONKeyOrder? {
    guard case .object(let members) = self else { return nil }
    return members.first { $0.key == key }?.value
  }

  /// The element at `index` of an array.
  subscript(index: Int) -> JSONKeyOrder? {
    guard case .array(let elements) = self, elements.indices.contains(index) else { return nil }
    return elements[index]
  }

  /// The structure of `data`; `nil` when it is not one complete JSON value.
  static func scan(_ data: Data) -> JSONKeyOrder? {
    var scanner = Scanner(bytes: Array(data))
    guard let value = scanner.value() else { return nil }
    scanner.skipSpace()
    return scanner.atEnd ? value : nil
  }

  private struct Scanner {
    let bytes: [UInt8]
    var position = 0

    var atEnd: Bool { position >= bytes.count }

    mutating func skipSpace() {
      while position < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[position]) {
        position += 1
      }
    }

    mutating func value() -> JSONKeyOrder? {
      skipSpace()
      guard position < bytes.count else { return nil }
      switch bytes[position] {
      case UInt8(ascii: "{"): return object()
      case UInt8(ascii: "["): return array()
      case UInt8(ascii: "\""): return string() == nil ? nil : .scalar
      default: return literal()
      }
    }

    private mutating func object() -> JSONKeyOrder? {
      position += 1
      var members: [(key: String, value: JSONKeyOrder)] = []
      skipSpace()
      if position < bytes.count, bytes[position] == UInt8(ascii: "}") {
        position += 1
        return .object(members)
      }
      while true {
        skipSpace()
        guard position < bytes.count, bytes[position] == UInt8(ascii: "\""),
          let key = string()
        else { return nil }
        skipSpace()
        guard position < bytes.count, bytes[position] == UInt8(ascii: ":") else { return nil }
        position += 1
        guard let member = value() else { return nil }
        members.append((key, member))
        skipSpace()
        guard position < bytes.count else { return nil }
        if bytes[position] == UInt8(ascii: ",") {
          position += 1
        } else if bytes[position] == UInt8(ascii: "}") {
          position += 1
          return .object(members)
        } else {
          return nil
        }
      }
    }

    private mutating func array() -> JSONKeyOrder? {
      position += 1
      var elements: [JSONKeyOrder] = []
      skipSpace()
      if position < bytes.count, bytes[position] == UInt8(ascii: "]") {
        position += 1
        return .array(elements)
      }
      while true {
        guard let element = value() else { return nil }
        elements.append(element)
        skipSpace()
        guard position < bytes.count else { return nil }
        if bytes[position] == UInt8(ascii: ",") {
          position += 1
        } else if bytes[position] == UInt8(ascii: "]") {
          position += 1
          return .array(elements)
        } else {
          return nil
        }
      }
    }

    /// A string token, unescaped by `JSONDecoder` itself.
    private mutating func string() -> String? {
      let start = position
      position += 1
      while position < bytes.count {
        switch bytes[position] {
        case UInt8(ascii: "\\"):
          position += 2
        case UInt8(ascii: "\""):
          position += 1
          return try? JSONDecoder().decode(String.self, from: Data(bytes[start..<position]))
        default:
          position += 1
        }
      }
      return nil
    }

    /// A number, `true`, `false` or `null`: its bytes are skipped.
    private mutating func literal() -> JSONKeyOrder? {
      let start = position
      while position < bytes.count {
        let byte = bytes[position]
        if [0x20, 0x09, 0x0A, 0x0D].contains(byte) || byte == UInt8(ascii: ",")
          || byte == UInt8(ascii: "]") || byte == UInt8(ascii: "}")
        {
          break
        }
        position += 1
      }
      return position > start ? .scalar : nil
    }
  }
}

extension JSONValue {
  /// This schema with an `x-order` hint next to every `properties` map whose
  /// keys were written in `order` other than sorted, so the ordered writer
  /// (``orderedSchemaText``) writes the same bytes again. Walks the schema
  /// exactly as the writer does; a map that already has a hint keeps it.
  func withPropertyOrder(from order: JSONKeyOrder) -> JSONValue {
    switch (self, order) {
    case (.object(var dict), .object(let members)):
      var seen: Set<String> = []
      for (key, child) in members where seen.insert(key).inserted {
        guard let value = dict[key] else { continue }
        if key == Self.propertyOrderKey, case .array = value { continue }
        if key == "properties", case .object(var properties) = value,
          case .object(let written) = child
        {
          var names: [String] = []
          var named: Set<String> = []
          for (name, schemaOrder) in written where named.insert(name).inserted {
            guard let schema = properties[name] else { continue }
            properties[name] = schema.withPropertyOrder(from: schemaOrder)
            names.append(name)
          }
          dict[key] = .object(properties)
          if names != names.sorted(), dict[Self.propertyOrderKey] == nil {
            dict[Self.propertyOrderKey] = .array(names.map(JSONValue.string))
          }
        } else {
          dict[key] = value.withPropertyOrder(from: child)
        }
      }
      return .object(dict)
    case (.array(let values), .array(let elements)) where values.count == elements.count:
      return .array(zip(values, elements).map { $0.withPropertyOrder(from: $1) })
    default:
      return self
    }
  }
}

extension OpenRouterChatRequest {
  /// Decodes a request body losslessly, schema property order included:
  /// `try OpenRouterChatRequest(encodedBody: request.encodedBody())` encodes
  /// to the same bytes again.
  ///
  /// A plain `JSONDecoder` keeps every value but not the order a function's
  /// `parameters` or a `json_schema` response format listed its properties
  /// in (Foundation's decoder hands objects over unordered), so those would
  /// be written sorted. This initializer reads that order from the bytes and
  /// keeps it as `x-order` hints.
  ///
  /// - Throws: A `DecodingError` when `encodedBody` is not a request.
  public init(encodedBody: Data) throws {
    self = try JSONDecoder().decode(OpenRouterChatRequest.self, from: encodedBody)
    guard let order = JSONKeyOrder.scan(encodedBody) else { return }
    if var tools, let written = order["tools"] {
      for index in tools.indices {
        guard case .function(var tool) = tools[index],
          let parameters = written[index]?["function"]?["parameters"]
        else { continue }
        tool.function.parameters = tool.function.parameters.withPropertyOrder(from: parameters)
        tools[index] = .function(tool)
      }
      self.tools = tools
    }
    if case .jsonSchema(let name, let strict, let schema)? = responseFormat,
      let written = order["response_format"]?["json_schema"]?["schema"]
    {
      responseFormat = .jsonSchema(
        name: name, strict: strict, schema: schema.withPropertyOrder(from: written))
    }
  }
}
