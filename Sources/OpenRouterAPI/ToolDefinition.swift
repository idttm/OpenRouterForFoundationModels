import Foundation

/// OpenAI-style tool definition for chat completions.
package struct ToolDefinition: Sendable, Hashable, Codable {
  package var type: String
  package var function: FunctionDescription

  package init(name: String, description: String?, parameters: JSONValue) {
    self.type = "function"
    self.function = FunctionDescription(
      name: name,
      description: description,
      parameters: parameters
    )
  }

  package struct FunctionDescription: Sendable, Hashable, Codable {
    package var name: String
    package var description: String?
    package var parameters: JSONValue

    package init(name: String, description: String?, parameters: JSONValue) {
      self.name = name
      self.description = description
      self.parameters = parameters
    }

    private enum CodingKeys: String, CodingKey {
      case name, description, parameters
    }

    package func encode(to encoder: Encoder) throws {
      var c = encoder.container(keyedBy: CodingKeys.self)
      try c.encode(name, forKey: .name)
      try c.encodeIfPresent(description, forKey: .description)
      // Arguments are generated in schema order, so the order is kept on the wire.
      try c.encode(OrderedSchema(parameters), forKey: .parameters)
    }
  }
}

package enum ToolChoice: Sendable, Hashable, Codable {
  case none
  case auto
  case required
  case function(name: String)

  package init(from decoder: Decoder) throws {
    if let s = try? decoder.singleValueContainer().decode(String.self) {
      switch s {
      case "none": self = .none
      case "auto": self = .auto
      case "required": self = .required
      default:
        throw DecodingError.dataCorrupted(
          .init(codingPath: decoder.codingPath, debugDescription: "Unknown tool_choice '\(s)'")
        )
      }
      return
    }
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let type = try c.decode(String.self, forKey: .type)
    guard type == "function" else {
      throw DecodingError.dataCorruptedError(
        forKey: .type, in: c, debugDescription: "Expected function tool_choice"
      )
    }
    let fn = try c.nestedContainer(keyedBy: FunctionKeys.self, forKey: .function)
    self = .function(name: try fn.decode(String.self, forKey: .name))
  }

  package func encode(to encoder: Encoder) throws {
    switch self {
    case .none:
      var c = encoder.singleValueContainer()
      try c.encode("none")
    case .auto:
      var c = encoder.singleValueContainer()
      try c.encode("auto")
    case .required:
      var c = encoder.singleValueContainer()
      try c.encode("required")
    case .function(let name):
      var c = encoder.container(keyedBy: CodingKeys.self)
      try c.encode("function", forKey: .type)
      var fn = c.nestedContainer(keyedBy: FunctionKeys.self, forKey: .function)
      try fn.encode(name, forKey: .name)
    }
  }

  private enum CodingKeys: String, CodingKey { case type, function }
  private enum FunctionKeys: String, CodingKey { case name }
}
