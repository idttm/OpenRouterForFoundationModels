import Foundation
import FoundationModels
import Testing

@testable import OpenRouterForFoundationModels

@Suite struct ModelAndLanguageModelTests {
  @Test func featuresSetMirrorsCapabilities() {
    let m = OpenRouterModel(
      id: "x",
      capabilities: .init(
        toolCalling: true,
        guidedGeneration: true,
        vision: true,
        samplingParams: true,
        reasoning: true
      ),
      isCatalogBacked: true
    )
    #expect(m.supports(.toolCalling))
    #expect(m.supports(.vision))
    #expect(m.supports(.reasoning))
    #expect(m.features.contains(.sampling))
    #expect(!m.supports(.video))
  }

  @Test func uiConfigurationExposesEffortAndBadges() {
    let m = OpenRouterModel(
      id: "x:free",
      name: "Free X",
      capabilities: .init(toolCalling: true, reasoning: true),
      reasoning: .init(
        supportedEfforts: [.high, .medium, .low],
        defaultEffort: .medium,
        defaultEnabled: true
      ),
      isFree: true,
      isCatalogBacked: true
    )
    let ui = m.uiConfiguration
    #expect(ui.isFree)
    #expect(ui.supportsTools)
    #expect(ui.showReasoningControls)
    #expect(ui.effortOptions.contains(.high))
    #expect(ui.featureLabels.contains("Tools"))
    #expect(ui.featureLabels.contains("Reasoning"))
  }

  @Test func languageModelCapabilitiesFollowCatalog() {
    let m = OpenRouterModel(
      id: "x",
      capabilities: .init(toolCalling: true, guidedGeneration: true, vision: false, reasoning: true),
      isCatalogBacked: true
    )
    let lm = OpenRouterLanguageModel(name: m, auth: .apiKey("k"))
    #expect(lm.capabilities.contains(.toolCalling))
    #expect(lm.capabilities.contains(.guidedGeneration))
    #expect(lm.capabilities.contains(.reasoning))
    #expect(!lm.capabilities.contains(.vision))
    #expect(lm.uiConfiguration.supportsTools)
  }

  @Test func executorConfigurationIncludesAuthAndModel() {
    let m = OpenRouterModel(id: "a/b", isCatalogBacked: true)
    let lm = OpenRouterLanguageModel(
      name: m,
      auth: .apiKey("k"),
      reasoning: .effort(.medium),
      fallbackModels: ["c/d"],
      provider: .init(sort: .latency),
      plugins: [.web],
      strictCapabilities: true
    )
    let cfg = lm.executorConfiguration
    #expect(cfg.model.id == "a/b")
    #expect(cfg.fallbackModels == ["c/d"])
    #expect(cfg.fixedReasoning == .effort(.medium))
    #expect(cfg.plugins == [.web])
    #expect(cfg.strictCapabilities)
  }

  @Test func modelFilterPresets() {
    #expect(ModelFilter.free.freeOnly == true)
    #expect(ModelFilter.freeWithTools.requiresTools == true)
    #expect(ModelFilter.freeWithReasoning.requiresReasoning == true)
    #expect(ModelUseCase.freeAgent.filter.requiresTools == true)
    #expect(ModelUseCase.freeChat.filter.freeOnly == true)
  }

  @Test func modelFilterMatchesMinContextAndPrice() {
    let cheap = OpenRouterModel(
      id: "c",
      contextLength: 8_000,
      pricing: .init(prompt: Decimal(string: "0.001"), completion: Decimal(string: "0.002")),
      isCatalogBacked: true
    )
    let big = OpenRouterModel(
      id: "b",
      contextLength: 200_000,
      pricing: .init(prompt: Decimal(string: "0.01"), completion: Decimal(string: "0.02")),
      isCatalogBacked: true
    )
    let f = ModelFilter(maxPromptPrice: Decimal(string: "0.005"), minContextLength: 100_000)
    #expect(!f.matches(cheap))  // context too small
    #expect(!f.matches(big))  // price too high

    let ok = OpenRouterModel(
      id: "ok",
      contextLength: 128_000,
      pricing: .init(prompt: Decimal(string: "0.001"), completion: Decimal(string: "0.002")),
      isCatalogBacked: true
    )
    #expect(f.matches(ok))
  }

  @Test func staticAutoAndFreeConstants() {
    #expect(OpenRouterModel.auto.id.contains("auto") || OpenRouterModel.auto.id == "openrouter/auto")
    #expect(OpenRouterModel.free.isFree || OpenRouterModel.free.id.contains("free"))
  }
}
