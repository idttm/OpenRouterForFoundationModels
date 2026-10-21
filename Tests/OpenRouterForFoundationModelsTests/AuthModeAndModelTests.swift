import Foundation
import FoundationModels
import Testing

@testable import OpenRouterForFoundationModels

@Suite struct AuthModeAndModelTests {
  @Test func languageModelCapabilitiesMirrorCatalog() {
    let model = OpenRouterModel(
      id: "x:free",
      capabilities: .init(
        toolCalling: true,
        guidedGeneration: true,
        vision: true,
        reasoning: true
      ),
      isFree: true,
      isCatalogBacked: true
    )
    let lm = OpenRouterLanguageModel(name: model, auth: .apiKey("k"))
    let caps = lm.capabilities
    #expect(caps.contains(.toolCalling))
    #expect(caps.contains(.guidedGeneration))
    #expect(caps.contains(.vision))
    #expect(caps.contains(.reasoning))
    #expect(lm.model.isFree)
    #expect(lm.uiConfiguration.supportsTools)
  }

  @Test func stringLiteralModelIsIdOnlyAndPermissive() {
    let raw: OpenRouterModel = "org/foo:free"
    #expect(raw.isFree)
    #expect(!raw.isCatalogBacked)
    #expect(raw.capabilities == .permissiveUnknown)
    // Explicit capabilities stay authoritative.
    let explicit = OpenRouterModel(id: "org/foo:free", capabilities: .unknown)
    #expect(explicit.capabilities == .unknown)
    #expect(!explicit.capabilities.toolCalling)
  }

  @Test func executorConfigurationIsHashable() throws {
    let a = OpenRouterLanguageModel(
      name: "m1",
      auth: .apiKey("k"),
      reasoning: .effort(.high),
      fallbackModels: ["m2"],
      provider: .init(sort: .price)
    )
    let b = OpenRouterLanguageModel(
      name: "m1",
      auth: .apiKey("k"),
      reasoning: .effort(.high),
      fallbackModels: ["m2"],
      provider: .init(sort: .price)
    )
    #expect(a.executorConfiguration == b.executorConfiguration)
    #expect(a.executorConfiguration.hashValue == b.executorConfiguration.hashValue)

    let executor = try OpenRouterExecutor(configuration: a.executorConfiguration)
    _ = executor
  }

  @Test func authModesAreDistinct() {
    let key = AuthMode.apiKey("a")
    let proxy = AuthMode.proxied(headers: ["X-App-Token": "t"])
    #expect(key != proxy)
    #expect(AuthMode.apiKey("a") == AuthMode.apiKey("a"))
  }

  @Test func authModeDescriptionsRedactSecrets() {
    let key = AuthMode.apiKey("sk-or-v1-super-secret-value")
    let proxy = AuthMode.proxied(headers: ["X-App-Token": "top-secret-token", "X-Other": "x"])
    let keyDesc = String(describing: key)
    let proxyDesc = String(describing: proxy)
    #expect(!keyDesc.contains("super-secret"))
    #expect(keyDesc.contains("redacted"))
    #expect(!proxyDesc.contains("top-secret-token"))
    #expect(proxyDesc.contains("X-App-Token"))
    #expect(key.embedsClientSecret)
    #expect(!proxy.embedsClientSecret)
  }

  @Test func endpointPolicyRejectsAPIKeyOnCustomHost() throws {
    let evil = URL(string: "https://evil.example/v1")!
    #expect(throws: OpenRouterError.self) {
      try EndpointPolicy.validateBaseURL(evil, for: .apiKey("sk-test"))
    }
    let ok = URL(string: "https://openrouter.ai/api/v1")!
    try EndpointPolicy.validateBaseURL(ok, for: .apiKey("sk-test"))
  }

  @Test func sanitizeProxyHeadersStripsAuthorization() {
    let cleaned = EndpointPolicy.sanitizeProxyHeaders([
      "Authorization": "Bearer stolen",
      "X-App-Token": "ok",
      "Host": "evil",
    ])
    #expect(cleaned["Authorization"] == nil)
    #expect(cleaned["Host"] == nil)
    #expect(cleaned["X-App-Token"] == "ok")
  }
}


