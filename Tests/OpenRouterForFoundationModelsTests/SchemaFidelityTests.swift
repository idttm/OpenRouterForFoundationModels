import Foundation
import FoundationModels
import Testing

@testable import OpenRouterAPI
@_spi(Testing) @testable import OpenRouterForFoundationModels

// A realistic tool shape: `present_options` takes buttons as `{label, command}`.
// Declared order differs from alphabetical order on both levels.

@Generable(description: "One button")
struct FixtureOption {
  @Guide(description: "Button label")
  var label: String
  @Guide(description: "Command sent when the button is tapped")
  var command: String
}

@Generable
struct FixturePresentOptionsArguments {
  @Guide(description: "Question shown above the buttons")
  var title: String
  @Guide(description: "The buttons", .count(1...4))
  var options: [FixtureOption]
}

struct FixturePresentOptionsTool: Tool {
  let name = "present_options"
  let description = "Shows tappable buttons."
  func call(arguments: FixturePresentOptionsArguments) async throws -> String {
    arguments.options.map(\.label).joined(separator: ",")
  }
}

@Generable
struct FixtureGuided {
  @Guide(description: "Think first")
  var reasoning: String
  @Guide(.range(1...10))
  var score: Int
  @Guide(.minimum(0.5))
  var ratio: Double
  @Guide(.anyOf(["low", "high"]))
  var level: String
  @Guide(.pattern(#/[a-z]+/#))
  var slug: String
  var answer: String
}

@Generable
struct FixtureWithOptional {
  var title: String
  var note: String?
}

/// Property order, generation guides, `strict` and the response-format name.
@Suite struct SchemaFidelityTests {
  private static let guidedReply =
    #"{"reasoning":"r","score":5,"ratio":0.75,"level":"low","slug":"abc","answer":"a"}"#

  private func structuredModel(
    _ transport: ScriptedOpenRouterTransport,
    structuredOutput: OpenRouterStructuredOutput = .default
  ) -> OpenRouterLanguageModel {
    SessionFixture.model(
      id: "fixture/structured",
      transport: transport,
      guidedGeneration: true,
      options: OpenRouterRequestOptions(retry: .disabled, structuredOutput: structuredOutput)
    )
  }

  private func jsonSchema(_ body: Data) throws -> [String: Any] {
    let format = try #require(try SessionFixture.object(body)["response_format"] as? [String: Any])
    return try #require(format["json_schema"] as? [String: Any])
  }

  // MARK: - Order

  @Test func presentOptionsToolKeepsFieldOrderAndBothRequiredFields() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [SessionFixture.textReply(["ok"])])
    let session = LanguageModelSession(
      model: SessionFixture.model(id: "fixture/tools", transport: transport),
      tools: [FixturePresentOptionsTool()]
    )

    _ = try await session.respond(to: "Offer two choices.")

    let body = try #require(await transport.requestBodies.first)
    let text = SessionFixture.text(body)
    // Declared order, not alphabetical ("options" / "command" would come first).
    #expect(text.contains(#""properties":{"title":"#))
    #expect(text.contains(#""properties":{"label":"#))
    #expect(text.contains(#""required":["label","command"]"#))
    #expect(!text.contains("x-order"))

    let tools = try #require(try SessionFixture.object(body)["tools"] as? [[String: Any]])
    let function = try #require(tools.first?["function"] as? [String: Any])
    #expect(function["name"] as? String == "present_options")
    let parameters = try #require(function["parameters"] as? [String: Any])
    #expect(parameters["required"] as? [String] == ["title", "options"])
    let properties = try #require(parameters["properties"] as? [String: Any])
    let options = try #require(properties["options"] as? [String: Any])
    #expect(options["minItems"] as? Int == 1)
    #expect(options["maxItems"] as? Int == 4)
    let definitions = try #require(parameters["$defs"] as? [String: Any])
    let option = try #require(definitions.values.first as? [String: Any])
    let optionProperties = (option["properties"] as? [String: Any]) ?? [:]
    #expect(Set(optionProperties.keys) == ["label", "command"])
    #expect(option["additionalProperties"] as? Bool == false)
  }

  @Test func responseFormatKeepsGuidesAndDeclaredOrder() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [SessionFixture.textReply([Self.guidedReply])])
    let session = LanguageModelSession(model: structuredModel(transport))

    let response = try await session.respond(to: "Score it.", generating: FixtureGuided.self)
    #expect(response.content.score == 5)

    let body = try #require(await transport.requestBodies.first)
    #expect(SessionFixture.text(body).contains(#""properties":{"reasoning":"#))
    #expect(!SessionFixture.text(body).contains("x-order"))

    let format = try jsonSchema(body)
    #expect(format["name"] as? String == "response")
    #expect(format["strict"] as? Bool == true)
    let schema = try #require(format["schema"] as? [String: Any])
    let properties = try #require(schema["properties"] as? [String: Any])
    let score = try #require(properties["score"] as? [String: Any])
    #expect(score["minimum"] as? Int == 1)
    #expect(score["maximum"] as? Int == 10)
    #expect((properties["ratio"] as? [String: Any])?["minimum"] as? Double == 0.5)
    #expect((properties["level"] as? [String: Any])?["enum"] as? [String] == ["low", "high"])
    #expect((properties["slug"] as? [String: Any])?["pattern"] as? String == "[a-z]+")
    #expect(schema["title"] == nil)
  }

  // MARK: - strict

  @Test func strictOnlyWhenEveryPropertyIsRequired() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [
      SessionFixture.textReply([#"{"title":"t"}"#]),
      SessionFixture.textReply([Self.guidedReply]),
    ])
    let session = LanguageModelSession(model: structuredModel(transport))

    let optional = try await session.respond(to: "Title only.", generating: FixtureWithOptional.self)
    #expect(optional.content.title == "t")
    let first = try #require(await transport.requestBodies.first)
    #expect(try jsonSchema(first)["strict"] as? Bool == false)
    let required = try #require((try jsonSchema(first)["schema"] as? [String: Any])?["required"] as? [String])
    #expect(required == ["title"])

    _ = try await session.respond(to: "All of it.", generating: FixtureGuided.self)
    let second = try #require(await transport.requestBodies.last)
    #expect(try jsonSchema(second)["strict"] as? Bool == true)
  }

  @Test func strictNeverPolicySendsFalse() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [SessionFixture.textReply([Self.guidedReply])])
    let session = LanguageModelSession(
      model: structuredModel(transport, structuredOutput: OpenRouterStructuredOutput(strictness: .never))
    )

    _ = try await session.respond(to: "Score it.", generating: FixtureGuided.self)

    let body = try #require(await transport.requestBodies.first)
    #expect(try jsonSchema(body)["strict"] as? Bool == false)
  }

  @Test func strictCompatibilityChecksEveryObject() {
    let compatible: JSONValue = [
      "type": "object",
      "properties": ["a": ["type": "string"], "b": ["type": "array", "items": ["$ref": "#/$defs/B"]]],
      "required": ["a", "b"],
      "$defs": ["B": ["type": "object", "properties": ["x": ["type": "integer"]], "required": ["x"]]],
    ]
    #expect(RequestBuilder.isStrictCompatible(compatible))

    var optionalInDefinition = compatible
    if case .object(var root) = optionalInDefinition {
      root["$defs"] = ["B": ["type": "object", "properties": ["x": ["type": "integer"]], "required": []]]
      optionalInDefinition = .object(root)
    }
    #expect(!RequestBuilder.isStrictCompatible(optionalInDefinition))
    #expect(!RequestBuilder.isStrictCompatible(["type": "string"]))
    #expect(!RequestBuilder.isStrictCompatible(["type": "object", "allOf": [["type": "object"]]]))
  }

  // MARK: - Name

  @Test func hostNamesTheResponseFormat() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [
      SessionFixture.textReply([Self.guidedReply]),
      SessionFixture.textReply([Self.guidedReply]),
      SessionFixture.textReply([Self.guidedReply]),
    ])
    let named = LanguageModelSession(
      model: structuredModel(transport, structuredOutput: OpenRouterStructuredOutput(name: .fixed("trip plan!")))
    )
    _ = try await named.respond(to: "One.", generating: FixtureGuided.self)
    _ = try await named.respond(
      to: "Two.",
      generating: FixtureGuided.self,
      metadata: [OpenRouterRequestMetadata.responseFormatName: "per_request"]
    )
    let bySchema = LanguageModelSession(
      model: structuredModel(transport, structuredOutput: OpenRouterStructuredOutput(name: .schemaName))
    )
    _ = try await bySchema.respond(to: "Three.", generating: FixtureGuided.self)

    let names = try await transport.requestBodies.map { try jsonSchema($0)["name"] as? String }
    #expect(names == ["trip_plan_", "per_request", "FixtureGuided"])
  }

  @Test func namesAreSanitizedForJSONSchema() {
    #expect(RequestBuilder.sanitizedName("Trip-Plan_2") == "Trip-Plan_2")
    #expect(RequestBuilder.sanitizedName("a b/c") == "a_b_c")
    #expect(RequestBuilder.sanitizedName("   ") == "response")
    #expect(RequestBuilder.sanitizedName("???") == "response")
    #expect(RequestBuilder.sanitizedName(String(repeating: "x", count: 100)).count == 64)
  }
}
