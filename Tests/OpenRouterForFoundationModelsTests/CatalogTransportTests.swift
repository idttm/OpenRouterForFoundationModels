import Foundation
import Testing

@_spi(Testing) @testable import OpenRouterForFoundationModels

/// 0.4.0: a catalog on the host's own transport (a relay), and the catalog's
/// `max_completion_tokens` on `OpenRouterModel`.
@Suite struct CatalogTransportTests {
  @Test("A relay catalog fetches through the given transport with the relay's headers only")
  func catalogUsesTheGivenTransport() async throws {
    let body = #"""
      {"data":[{"id":"vendor/model-a","context_length":1000,
        "top_provider":{"max_completion_tokens":321},"supported_parameters":["tools"]}]}
      """#
    let transport = ScriptedOpenRouterTransport(replies: [.init(body: Data(body.utf8))])
    let catalog = try OpenRouterModelCatalog(
      auth: .proxied(headers: ["X-Relay-Session": "fixture", "Authorization": "Bearer smuggled"]),
      baseURL: URL(string: "https://relay.example/v1")!,
      transport: transport
    )

    let models = try await catalog.refresh()

    #expect(models.first?.maxCompletionTokens == 321)
    #expect(models.first?.capabilities.toolCalling == true)
    let sent = try #require(await transport.requests.first)
    #expect(sent.url?.absoluteString == "https://relay.example/v1/models")
    #expect(sent.value(forHTTPHeaderField: "X-Relay-Session") == "fixture")
    #expect(sent.value(forHTTPHeaderField: "Authorization") == nil)
  }

  @Test("An API key catalog for a custom host is refused before anything is sent")
  func keyCatalogForCustomHostIsRefused() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [])
    #expect(throws: OpenRouterError.self) {
      _ = try OpenRouterModelCatalog(
        auth: .apiKey("sk-or-fixture"),
        baseURL: URL(string: "https://relay.example/v1")!,
        transport: transport
      )
    }
    #expect(await transport.requests.isEmpty)
    #expect(OpenRouterModel(id: "vendor/x").maxCompletionTokens == nil)
  }
}
