import Foundation
import Testing

@testable import OpenRouterAPI

@Suite struct RequestEncodeTests {
  @Test func encodesReasoningProviderAndFallbacks() throws {
    let req = ChatCompletionRequest(
      model: "anthropic/claude-sonnet-5",
      messages: [.user("hi")],
      stream: true,
      maxTokens: 100,
      models: ["anthropic/claude-sonnet-5", "openai/gpt-4o"],
      provider: .init(requireParameters: true, zdr: true, sort: .price),
      plugins: [.web],
      reasoning: .init(effort: .high)
    )
    let data = try JSONEncoder().encode(req)
    let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(obj["model"] as? String == "anthropic/claude-sonnet-5")
    #expect((obj["models"] as? [String])?.count == 2)
    let reasoning = try #require(obj["reasoning"] as? [String: Any])
    #expect(reasoning["effort"] as? String == "high")
    let provider = try #require(obj["provider"] as? [String: Any])
    #expect(provider["sort"] as? String == "price")
    #expect(provider["require_parameters"] as? Bool == true)
    #expect(provider["zdr"] as? Bool == true)
  }
}
