import Foundation
import Testing

@testable import OpenRouterForFoundationModels

@Suite struct EndpointAndErrorTests {
  @Test func proxyAllowsLoopbackHTTPOnly() {
    #expect(EndpointPolicy.isAllowedProxyURL(URL(string: "https://api.example.com/v1")!))
    #expect(EndpointPolicy.isAllowedProxyURL(URL(string: "http://127.0.0.1:8080/v1")!))
    #expect(EndpointPolicy.isAllowedProxyURL(URL(string: "http://localhost/v1")!))
    #expect(!EndpointPolicy.isAllowedProxyURL(URL(string: "http://evil.example/v1")!))
    #expect(!EndpointPolicy.isAllowedProxyURL(URL(string: "ftp://openrouter.ai/v1")!))
  }

  @Test func apiKeyModeRejectsUserinfoURL() {
    let url = URL(string: "https://user:pass@openrouter.ai/api/v1")!
    #expect(throws: OpenRouterError.self) {
      try EndpointPolicy.validateBaseURL(url, for: .apiKey("k"))
    }
  }

  @Test func sanitizeStripsCRLFAndProtectedHeaders() {
    let cleaned = EndpointPolicy.sanitizeProxyHeaders([
      "X-App-Token": "tok\r\nen",
      "Authorization": "Bearer x",
      "Cookie": "a=b",
      "Content-Type": "text/plain",
      "X-Custom": "ok",
    ])
    #expect(cleaned["Authorization"] == nil)
    #expect(cleaned["Cookie"] == nil)
    #expect(cleaned["Content-Type"] == nil)
    #expect(cleaned["X-App-Token"] == "token")
    #expect(cleaned["X-Custom"] == "ok")
  }

  @Test func openRouterErrorSanitizeRedactsKeys() {
    let raw = "bad key sk-or-v1-abcdef0123456789 and Bearer xyz.secret.token"
    let s = OpenRouterError.sanitize(raw)
    #expect(!s.contains("abcdef"))
    #expect(!s.contains("xyz.secret"))
    #expect(s.contains("<redacted>"))
  }

  @Test func catalogSeedDedupesDuplicateIDs() async throws {
    let a = OpenRouterModel(id: "dup/id", name: "First", isCatalogBacked: true)
    let b = OpenRouterModel(
      id: "dup/id",
      name: "Second",
      capabilities: .init(toolCalling: true),
      isCatalogBacked: true
    )
    // Injection init (no network)
    let client = OpenRouterClient(
      configuration: .init(auth: .proxied(headers: [:]), baseURL: URL(string: "https://openrouter.ai/api/v1")!)
    )
    // Use package seed via catalog package init
    let catalog = OpenRouterModelCatalog(client: client)
    await catalog.seed([a, b])
    let hit = await catalog.model(id: "dup/id")
    #expect(hit?.name == "Second")
  }
}
