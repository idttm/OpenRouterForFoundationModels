import Testing

@testable import OpenRouterForFoundationModels

@Suite struct ReasoningPolicyTests {
  @Test func clampsUnsupportedEffortDown() {
    let supported: [OpenRouterReasoning.Effort] = [.high, .medium, .low]
    #expect(ReasoningPolicy.clamp(.max, supported: supported) == .high)
    #expect(ReasoningPolicy.clamp(.xhigh, supported: supported) == .high)
    #expect(ReasoningPolicy.clamp(.medium, supported: supported) == .medium)
    #expect(ReasoningPolicy.clamp(.minimal, supported: supported) == .low)
  }

  @Test func fixedEffortWins() throws {
    let model = OpenRouterModel(
      id: "test/model",
      capabilities: .init(reasoning: true),
      reasoning: .init(
        supportedEfforts: [.high, .medium, .low],
        defaultEffort: .medium,
        defaultEnabled: true
      )
    )
    let config = try ReasoningPolicy.resolve(
      fixed: .effort(.high),
      frameworkLevel: .light,
      model: model,
      strict: true
    )
    #expect(config?.effort?.rawValue == "high")
  }

  @Test func frameworkHintMaps() throws {
    let model = OpenRouterModel(
      id: "test/model",
      capabilities: .init(reasoning: true),
      reasoning: .init(supportedEfforts: [.high, .medium, .low])
    )
    let config = try ReasoningPolicy.resolve(
      fixed: nil,
      frameworkLevel: .deep,
      model: model,
      strict: true
    )
    #expect(config?.effort?.rawValue == "high")
  }

  @Test func strictThrowsWhenNoReasoning() {
    let model = OpenRouterModel(
      id: "test/plain",
      capabilities: .init(reasoning: false)
    )
    #expect(throws: OpenRouterError.self) {
      _ = try ReasoningPolicy.resolve(
        fixed: .effort(.high),
        frameworkLevel: nil,
        model: model,
        strict: true
      )
    }
  }

  @Test func nonStrictDropsUnsupportedReasoning() throws {
    let model = OpenRouterModel(
      id: "test/plain",
      capabilities: .init(reasoning: false)
    )
    let config = try ReasoningPolicy.resolve(
      fixed: .effort(.high),
      frameworkLevel: nil,
      model: model,
      strict: false
    )
    #expect(config == nil)
  }

  @Test func disabledMapsToNoneUnlessMandatory() throws {
    let optional = OpenRouterModel(
      id: "opt",
      capabilities: .init(reasoning: true),
      reasoning: .init(supportedEfforts: [.high, .medium, .none], mandatory: false)
    )
    let disabled = try ReasoningPolicy.resolve(
      fixed: .disabled,
      frameworkLevel: nil,
      model: optional,
      strict: true
    )
    #expect(disabled?.effort?.rawValue == "none")

    let mandatory = OpenRouterModel(
      id: "must",
      capabilities: .init(reasoning: true),
      reasoning: .init(
        supportedEfforts: [.high, .medium],
        defaultEffort: .medium,
        mandatory: true
      )
    )
    #expect(throws: OpenRouterError.self) {
      _ = try ReasoningPolicy.resolve(
        fixed: .disabled,
        frameworkLevel: nil,
        model: mandatory,
        strict: true
      )
    }
  }

  @Test func maxTokensPath() throws {
    let model = OpenRouterModel(
      id: "budget",
      capabilities: .init(reasoning: true),
      reasoning: .init(supportsMaxTokens: true)
    )
    let config = try ReasoningPolicy.resolve(
      fixed: .maxTokens(2048),
      frameworkLevel: nil,
      model: model,
      strict: true
    )
    #expect(config?.maxTokens == 2048)
  }

  @Test func customFrameworkLevelMapsNamedEffort() throws {
    let model = OpenRouterModel(
      id: "test/model",
      capabilities: .init(reasoning: true),
      reasoning: .init(supportedEfforts: [.xhigh, .high, .medium])
    )
    let config = try ReasoningPolicy.resolve(
      fixed: nil,
      frameworkLevel: .custom("xhigh"),
      model: model,
      strict: true
    )
    #expect(config?.effort?.rawValue == "xhigh")
  }
}
