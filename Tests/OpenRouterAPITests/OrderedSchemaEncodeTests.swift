import Foundation
import Testing

@testable import OpenRouterAPI

/// Schemas keep their declared property order on the wire; `x-order` never leaves.
@Suite struct OrderedSchemaEncodeTests {
  private let schema: JSONValue = [
    "type": "object",
    "x-order": ["zeta", "alpha", "mid"],
    "properties": [
      "alpha": ["type": "integer", "minimum": 1],
      "mid": [
        "type": "object",
        "x-order": ["second", "first"],
        "properties": ["first": ["type": "string"], "second": ["type": "string"]],
      ],
      "zeta": ["type": "string"],
      "unlisted": ["type": "boolean"],
    ],
    "required": ["zeta", "alpha", "mid"],
  ]

  @Test func requestBodyWritesPropertiesInDeclaredOrder() throws {
    let request = ChatCompletionRequest(
      model: "org/model",
      messages: [.user("hi")],
      tools: [.function(ToolDefinition(name: "pick", description: "d", parameters: schema))],
      responseFormat: .jsonSchema(name: "answer", strict: true, schema: schema)
    )

    let text = String(decoding: try RequestBodyEncoder.encode(request), as: UTF8.self)

    let ordered = #""properties":{"zeta":{"type":"string"},"alpha":{"minimum":1,"type":"integer"},"mid":{"properties":{"second":{"type":"string"},"first":{"type":"string"}},"type":"object"},"unlisted":{"type":"boolean"}}"#
    // Once for the tool parameters, once for response_format.
    #expect(text.components(separatedBy: ordered).count - 1 == 2)
    #expect(!text.contains("x-order"))
    #expect(!text.contains("orfm-raw-"))
    // Everything else is still the normal body.
    let object = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    #expect(object["model"] as? String == "org/model")
    #expect((object["response_format"] as? [String: Any])?["type"] as? String == "json_schema")
  }

  @Test func plainEncoderDropsTheHintsButKeepsEveryProperty() throws {
    let data = try JSONEncoder().encode(ResponseFormat.jsonSchema(name: "answer", strict: false, schema: schema))
    let text = String(decoding: data, as: UTF8.self)
    #expect(!text.contains("x-order"))
    let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let properties = try #require(
      ((object["json_schema"] as? [String: Any])?["schema"] as? [String: Any])?["properties"] as? [String: Any]
    )
    #expect(Set(properties.keys) == ["zeta", "alpha", "mid", "unlisted"])
  }

  @Test func aPropertyNamedXOrderIsStillSent() throws {
    let tricky: JSONValue = [
      "type": "object",
      "properties": ["x-order": ["type": "string"]],
      "required": ["x-order"],
    ]
    #expect(tricky.orderedSchemaText.contains(#""properties":{"x-order":{"type":"string"}}"#))
    guard case .object(let root) = tricky.removingPropertyOrder,
      case .object(let properties)? = root["properties"]
    else {
      Issue.record("schema shape changed")
      return
    }
    #expect(properties["x-order"] != nil)
  }

  @Test func numbersAndStringsAreValidJSON() throws {
    let value: JSONValue = ["n": 1.5, "i": 3, "s": "quote \" and \\ slash", "b": true, "z": nil]
    let text = value.orderedSchemaText
    let object = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    #expect(object["n"] as? Double == 1.5)
    #expect(object["i"] as? Int == 3)
    #expect(object["s"] as? String == "quote \" and \\ slash")
    #expect(object["b"] as? Bool == true)
    #expect(object["z"] is NSNull)
  }
}
