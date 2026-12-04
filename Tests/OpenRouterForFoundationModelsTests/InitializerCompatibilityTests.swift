import Foundation
import Testing

@_spi(Testing) @testable import OpenRouterForFoundationModels

/// 0.4.0 review: the 0.3 initializers still exist as declarations, and the
/// catalog keeps every good row of a list with a bad one.
@Suite struct InitializerCompatibilityTests {
  @Test("The 0.3 initializers of OpenRouterModel and OpenRouterModelCatalog are still declared")
  func oldInitializersAreFunctionValues() throws {
    let makeModel:
      (
        String, String?, Int?, OpenRouterModel.Pricing?, OpenRouterModel.Capabilities?,
        OpenRouterModel.ReasoningSupport?, Set<String>, Set<String>, String?, Bool?, Bool
      ) -> OpenRouterModel =
        OpenRouterModel
        .init(id:name:contextLength:pricing:capabilities:reasoning:supportedParameters:inputModalities:description:isFree:isCatalogBacked:)
    let model = makeModel("vendor/m", nil, 1000, nil, nil, nil, [], ["text"], nil, nil, false)
    #expect(model.id == "vendor/m")
    #expect(model.contextLength == 1000)
    #expect(model.maxCompletionTokens == nil)

    let makeCatalog: (AuthMode, URL, TimeInterval, AppAttribution?) throws -> OpenRouterModelCatalog =
      OpenRouterModelCatalog.init(auth:baseURL:cacheTTL:appAttribution:)
    _ = try makeCatalog(
      .proxied(headers: [:]), URL(string: "https://relay.example/v1")!, 60, nil)

    // The new parameters live on their own overloads.
    #expect(OpenRouterModel(id: "vendor/m", maxCompletionTokens: 64).maxCompletionTokens == 64)
    #expect(OpenRouterModel(id: "vendor/m").maxCompletionTokens == nil)
  }

  @Test("The catalog keeps the good rows of a list with a row it cannot read")
  func catalogSkipsBadRows() async throws {
    let body = #"""
      {"data":[{"id":"vendor/one","context_length":1000},
        {"context_length":2000},
        {"id":"vendor/odd","context_length":"lots"},
        {"id":"vendor/two","context_length":4000}]}
      """#
    let transport = ScriptedOpenRouterTransport(replies: [.init(body: Data(body.utf8))])
    let catalog = try OpenRouterModelCatalog(
      auth: .proxied(headers: [:]),
      baseURL: URL(string: "https://relay.example/v1")!,
      transport: transport
    )
    let models = try await catalog.refresh()
    #expect(models.map(\.id) == ["vendor/one", "vendor/odd", "vendor/two"])
    #expect(models.map(\.contextLength) == [1000, nil, 4000])
  }
}
