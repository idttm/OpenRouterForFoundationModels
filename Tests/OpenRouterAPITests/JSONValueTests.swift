import Foundation
import Testing

@testable import OpenRouterAPI

@Suite struct JSONValueTests {
  @Test func roundTripsPrimitivesAndContainers() throws {
    let value: JSONValue = [
      "null": nil,
      "bool": true,
      "int": 3,
      "float": 1.5,
      "string": "hi",
      "array": [1, "two", false],
      "object": ["nested": "x"],
    ]
    let data = try JSONEncoder().encode(value)
    let decoded = try JSONDecoder().decode(JSONValue.self, from: data)
    #expect(decoded == value)
  }

  @Test func parsedAndJsonText() {
    let parsed = JSONValue.parsed(#"{"a":1,"b":"z"}"#)
    #expect(parsed != nil)
    if case .object(let obj) = parsed {
      #expect(obj["b"] == .string("z"))
    } else {
      Issue.record("expected object")
    }
    #expect(JSONValue.string("x").jsonText.contains("x"))
  }

  @Test func encodedFromEncodable() {
    struct Row: Encodable { var name: String; var n: Int }
    let value = JSONValue.encoded(Row(name: "t", n: 2))
    #expect(value != nil)
    if case .object(let obj) = value {
      #expect(obj["name"] == .string("t"))
    } else {
      Issue.record("expected object")
    }
  }
}
