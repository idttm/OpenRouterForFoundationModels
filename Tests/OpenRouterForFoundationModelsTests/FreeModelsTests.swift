import Foundation
import Testing

@testable import OpenRouterAPI
@testable import OpenRouterForFoundationModels

@Suite struct FreeModelsTests {
  @Test func detectsFreeBySuffixAndZeroPrice() {
    #expect(OpenRouterModel.detectFree(id: "tencent/hy3:free", pricing: nil))
    #expect(OpenRouterModel.detectFree(id: "openrouter/free", pricing: nil))
    let zeroPriced = OpenRouterModel.detectFree(
      id: "google/lyria-3-pro-preview",
      pricing: .init(prompt: 0, completion: 0)
    )
    #expect(zeroPriced)
    let paid = OpenRouterModel.detectFree(
      id: "openai/gpt-4o",
      pricing: .init(prompt: Decimal(string: "0.001"), completion: Decimal(string: "0.002"))
    )
    #expect(paid == false)
  }

  @Test func freeFilterAndUseCases() {
    let freeTools = OpenRouterModel(
      id: "org/a:free",
      capabilities: .init(toolCalling: true, reasoning: false),
      isFree: true,
      isCatalogBacked: true
    )
    let freeReason = OpenRouterModel(
      id: "org/b:free",
      capabilities: .init(toolCalling: false, reasoning: true),
      reasoning: .init(supportedEfforts: [.high, .low], defaultEffort: .high),
      isFree: true,
      isCatalogBacked: true
    )
    let paid = OpenRouterModel(
      id: "openai/gpt-4o",
      pricing: .init(prompt: 1, completion: 2),
      capabilities: .init(toolCalling: true, reasoning: true),
      isFree: false,
      isCatalogBacked: true
    )
    let freeVision = OpenRouterModel(
      id: "org/c:free",
      capabilities: .init(vision: true),
      isFree: true,
      isCatalogBacked: true
    )

    let all = [freeTools, freeReason, paid, freeVision]

    let freeIDs = all.filter { ModelFilter.free.matches($0) }.map(\OpenRouterModel.id)
    #expect(freeIDs == ["org/a:free", "org/b:free", "org/c:free"])
    #expect(
      all.filter { ModelUseCase.freeAgent.filter.matches($0) }.map(\OpenRouterModel.id)
        == ["org/a:free"]
    )
    #expect(
      all.filter { ModelUseCase.freeReasoning.filter.matches($0) }.map(\OpenRouterModel.id)
        == ["org/b:free"]
    )
    #expect(
      all.filter { ModelUseCase.freeMultimodal.filter.matches($0) }.map(\OpenRouterModel.id)
        == ["org/c:free"]
    )
  }

  @Test func uiConfigurationFromCatalogModel() {
    let descriptor = ModelDescriptor(
      id: "tencent/hy3:free",
      name: "Hy3 Free",
      contextLength: 262_144,
      architecture: .init(inputModalities: ["text"]),
      pricing: .init(prompt: "0", completion: "0"),
      supportedParameters: ["tools", "reasoning", "reasoning_effort", "temperature"],
      reasoning: .init(
        supportedEfforts: ["high", "low", "none"],
        defaultEffort: "high",
        defaultEnabled: false,
        mandatory: false,
        supportsMaxTokens: false
      )
    )
    let model = OpenRouterModel(descriptor: descriptor)
    #expect(model.isFree)
    #expect(model.isCatalogBacked)
    #expect(model.supports(.toolCalling))
    #expect(model.supports(.reasoning))
    #expect(!model.supports(.vision))

    let ui = model.uiConfiguration
    #expect(ui.isFree)
    #expect(ui.showReasoningControls)
    #expect(ui.supportsTools)
    #expect(ui.effortOptions.contains(.high))
    #expect(!ui.effortOptions.contains(.none))
    #expect(ui.suggestedReasoning == .effort(.high))
    #expect(ui.featureLabels.contains("Tools"))
    #expect(ui.featureLabels.contains("Reasoning"))
  }

  @Test func resolveHandTypedFreeId() async throws {
    let free = OpenRouterModel(
      id: "tencent/hy3:free",
      name: "Hy3",
      capabilities: .init(toolCalling: true, reasoning: true),
      isFree: true,
      isCatalogBacked: true
    )
    let catalog = try OpenRouterModelCatalog(auth: .apiKey("test-key"))
    await catalog.seed([free])

    let resolved = try await catalog.resolve(id: "tencent/hy3:free", refreshIfNeeded: false)
    #expect(resolved.isCatalogBacked)
    #expect(resolved.capabilities.toolCalling)

    do {
      _ = try await catalog.resolve(id: "no/such:free", refreshIfNeeded: false)
      Issue.record("expected unknownModel")
    } catch ModelCatalogError.unknownModel(let id) {
      #expect(id == "no/such:free")
    }

    let soft = try await catalog.resolveIfPresent(id: "mystery:free", refreshIfNeeded: false)
    #expect(soft.isFree)
    #expect(!soft.isCatalogBacked)
    #expect(!soft.capabilities.toolCalling)  // unknown → conservative
  }

  @Test func catalogModelInitializerAppliesSuggestedReasoning() {
    let model = OpenRouterModel(
      id: "x:free",
      capabilities: .init(reasoning: true),
      reasoning: .init(defaultEffort: .medium, defaultEnabled: true),
      isFree: true,
      isCatalogBacked: true
    )
    let lm = OpenRouterLanguageModel(
      catalogModel: model,
      auth: .apiKey("test"),
      applySuggestedReasoning: true
    )
    #expect(lm.fixedReasoning == .effort(.medium))
    #expect(lm.uiConfiguration.isFree)
  }
}
