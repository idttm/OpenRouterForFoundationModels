import Foundation
import Testing

@testable import OpenRouterAPI

@Suite struct ModelsDecodeTests {
  @Test func decodesModelWithReasoning() throws {
    let json = """
      {
        "data": [
          {
            "id": "openai/gpt-5.6-luna",
            "name": "OpenAI: GPT-5.6 Luna",
            "context_length": 1050000,
            "architecture": {
              "modality": "text+image->text",
              "input_modalities": ["image", "text"],
              "output_modalities": ["text"]
            },
            "pricing": { "prompt": "0.000001", "completion": "0.000006" },
            "supported_parameters": ["tools", "structured_outputs", "temperature", "reasoning"],
            "reasoning": {
              "mandatory": false,
              "default_enabled": true,
              "supported_efforts": ["max", "high", "medium", "low", "none"],
              "default_effort": "medium"
            }
          }
        ]
      }
      """
    let decoded = try JSONDecoder().decode(ModelsListResponse.self, from: Data(json.utf8))
    #expect(decoded.data.count == 1)
    let m = decoded.data[0]
    #expect(m.id == "openai/gpt-5.6-luna")
    #expect(m.supportedParameters?.contains("tools") == true)
    #expect(m.reasoning?.defaultEffort == "medium")
    #expect(m.reasoning?.supportedEfforts?.contains("high") == true)
    #expect(m.architecture?.inputModalities?.contains("image") == true)
  }
}
