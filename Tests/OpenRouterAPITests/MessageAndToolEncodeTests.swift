import Foundation
import Testing

@testable import OpenRouterAPI

@Suite struct MessageAndToolEncodeTests {
  @Test func encodesToolAndMultimodalUserMessage() throws {
    let msg = Message(
      role: .user,
      content: .parts([
        .text(text: "look"),
        .imageURL(url: "data:image/png;base64,xx", detail: "auto"),
      ])
    )
    let data = try JSONEncoder().encode(msg)
    let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(obj["role"] as? String == "user")
    let parts = try #require(obj["content"] as? [[String: Any]])
    #expect(parts.count == 2)
    #expect(parts[0]["type"] as? String == "text")
    #expect(parts[1]["type"] as? String == "image_url")
  }

  @Test func encodesAssistantToolCallsAndToolResult() throws {
    let assistant = Message(
      role: .assistant,
      content: .text(""),
      toolCalls: [
        ToolCall(id: "call_1", function: FunctionCall(name: "get_weather", arguments: #"{"city":"SF"}"#))
      ]
    )
    let tool = Message.tool(id: "call_1", content: #"{"temp":68}"#)
    let a = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(assistant)) as? [String: Any]
    let t = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(tool)) as? [String: Any]
    #expect((a?["tool_calls"] as? [[String: Any]])?.first?["id"] as? String == "call_1")
    #expect(t?["role"] as? String == "tool")
    #expect(t?["tool_call_id"] as? String == "call_1")
  }

  @Test func encodesToolDefinitionAndToolChoice() throws {
    let tool = ToolDefinition(
      name: "search",
      description: "Search the web",
      parameters: ["type": "object", "properties": ["q": ["type": "string"]]]
    )
    let data = try JSONEncoder().encode(tool)
    let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(obj["type"] as? String == "function")
    let fn = try #require(obj["function"] as? [String: Any])
    #expect(fn["name"] as? String == "search")

    let choiceData = try JSONEncoder().encode(ToolChoice.required)
    #expect(String(data: choiceData, encoding: .utf8) == "\"required\"")
  }

  @Test func encodesResponseFormatJSONSchema() throws {
    let format = ResponseFormat.jsonSchema(
      name: "Trip",
      strict: true,
      schema: ["type": "object", "properties": ["city": ["type": "string"]]]
    )
    let data = try JSONEncoder().encode(format)
    let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(obj["type"] as? String == "json_schema")
    let schema = try #require(obj["json_schema"] as? [String: Any])
    #expect(schema["name"] as? String == "Trip")
    #expect(schema["strict"] as? Bool == true)
  }
}
