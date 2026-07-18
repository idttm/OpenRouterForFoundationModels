import Foundation
import OpenRouterForFoundationModels

/// User-configurable demo options (persisted where safe; secrets in Keychain only).
@Observable
@MainActor
final class DemoSettings {
  enum AuthKind: String, CaseIterable, Identifiable {
    case apiKey = "API Key (dev)"
    case proxied = "Proxied (prod pattern)"
    var id: String { rawValue }
  }

  enum EffortChoice: String, CaseIterable, Identifiable {
    case modelSuggested = "Model suggested"
    case max, xhigh, high, medium, low, minimal, none
    case disabled = "Disabled"
    var id: String { rawValue }

    var reasoning: OpenRouterReasoning? {
      switch self {
      case .modelSuggested: nil
      case .max: .effort(.max)
      case .xhigh: .effort(.xhigh)
      case .high: .effort(.high)
      case .medium: .effort(.medium)
      case .low: .effort(.low)
      case .minimal: .effort(.minimal)
      case .none: .effort(.none)
      case .disabled: .disabled
      }
    }
  }

  var authKind: AuthKind = .apiKey
  /// In-memory after Keychain load. Never log, print, or put in analytics.
  var apiKey: String = ""
  var proxyBaseURL: String = "https://api.yourapp.com/openrouter"
  /// In-memory after Keychain load. Never store in UserDefaults.
  var proxyAppToken: String = ""

  var handTypedModelID: String = "openrouter/auto"
  var selectedModel: OpenRouterModel?
  var effort: EffortChoice = .modelSuggested

  // Plugins
  var enableWebPlugin: Bool = false
  var webMaxResults: Int = 5
  var enableFileParser: Bool = false
  var enableResponseHealing: Bool = false
  var enableContextCompression: Bool = false

  // Provider preferences
  var preferZDR: Bool = false
  var denyDataCollection: Bool = false
  var allowFallbacks: Bool = true
  var providerSort: ProviderPreferences.Sort? = nil
  var fallbackModelsCSV: String = ""

  var strictCapabilities: Bool = true
  var enableClientTools: Bool = true

  /// User dismissed the global dev-key security card (non-secret preference).
  var dismissedDevKeyBanner: Bool = false

  var hasCredential: Bool {
    switch authKind {
    case .apiKey: !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    case .proxied: (try? baseURL()) != nil
    }
  }

  func loadFromStorage() {
    apiKey = KeychainStore.load(.apiKey) ?? ""
    proxyAppToken = KeychainStore.load(.proxyAppToken) ?? ""

    let d = UserDefaults.standard
    // Migration: older builds stored the proxy token in UserDefaults — remove it.
    if let legacy = d.string(forKey: "proxyAppToken"), !legacy.isEmpty {
      if proxyAppToken.isEmpty {
        proxyAppToken = legacy
        try? KeychainStore.save(.proxyAppToken, value: legacy)
      }
      d.removeObject(forKey: "proxyAppToken")
    }

    if let raw = d.string(forKey: "authKind"), let kind = AuthKind(rawValue: raw) {
      authKind = kind
    }
    proxyBaseURL = d.string(forKey: "proxyBaseURL") ?? proxyBaseURL
    handTypedModelID = d.string(forKey: "handTypedModelID") ?? handTypedModelID
    if let raw = d.string(forKey: "effort"), let e = EffortChoice(rawValue: raw) {
      effort = e
    }
    enableWebPlugin = d.bool(forKey: "enableWebPlugin")
    webMaxResults = d.object(forKey: "webMaxResults") as? Int ?? 5
    enableFileParser = d.bool(forKey: "enableFileParser")
    enableResponseHealing = d.bool(forKey: "enableResponseHealing")
    enableContextCompression = d.bool(forKey: "enableContextCompression")
    preferZDR = d.bool(forKey: "preferZDR")
    denyDataCollection = d.bool(forKey: "denyDataCollection")
    allowFallbacks = d.object(forKey: "allowFallbacks") as? Bool ?? true
    if let raw = d.string(forKey: "providerSort") {
      providerSort = ProviderPreferences.Sort(rawValue: raw)
    }
    fallbackModelsCSV = d.string(forKey: "fallbackModelsCSV") ?? ""
    strictCapabilities = d.object(forKey: "strictCapabilities") as? Bool ?? true
    enableClientTools = d.object(forKey: "enableClientTools") as? Bool ?? true
    dismissedDevKeyBanner = d.bool(forKey: "dismissedDevKeyBanner")
  }

  /// Persists non-secret preferences only. Never writes API keys or proxy tokens.
  func persistNonSecrets() {
    let d = UserDefaults.standard
    d.set(authKind.rawValue, forKey: "authKind")
    d.set(proxyBaseURL, forKey: "proxyBaseURL")
    d.removeObject(forKey: "proxyAppToken")  // belt-and-suspenders
    d.set(handTypedModelID, forKey: "handTypedModelID")
    d.set(effort.rawValue, forKey: "effort")
    d.set(enableWebPlugin, forKey: "enableWebPlugin")
    d.set(webMaxResults, forKey: "webMaxResults")
    d.set(enableFileParser, forKey: "enableFileParser")
    d.set(enableResponseHealing, forKey: "enableResponseHealing")
    d.set(enableContextCompression, forKey: "enableContextCompression")
    d.set(preferZDR, forKey: "preferZDR")
    d.set(denyDataCollection, forKey: "denyDataCollection")
    d.set(allowFallbacks, forKey: "allowFallbacks")
    d.set(providerSort?.rawValue, forKey: "providerSort")
    d.set(fallbackModelsCSV, forKey: "fallbackModelsCSV")
    d.set(strictCapabilities, forKey: "strictCapabilities")
    d.set(enableClientTools, forKey: "enableClientTools")
    d.set(dismissedDevKeyBanner, forKey: "dismissedDevKeyBanner")
  }

  func dismissDevKeyBanner() {
    dismissedDevKeyBanner = true
    persistNonSecrets()
  }

  func resetDevKeyBanner() {
    dismissedDevKeyBanner = false
    persistNonSecrets()
  }

  /// Show dismissible card when using a client-held API key and user has not dismissed it.
  var shouldShowDevKeyBanner: Bool {
    authKind == .apiKey && hasCredential && !dismissedDevKeyBanner
  }

  func saveSecretsToKeychain() throws {
    try KeychainStore.save(.apiKey, value: apiKey)
    try KeychainStore.save(.proxyAppToken, value: proxyAppToken)
  }

  func saveAPIKeyToKeychain() throws {
    try KeychainStore.save(.apiKey, value: apiKey)
  }

  func clearAPIKey() throws {
    apiKey = ""
    try KeychainStore.delete(.apiKey)
  }

  func clearProxyToken() throws {
    proxyAppToken = ""
    try KeychainStore.delete(.proxyAppToken)
  }

  func authMode() throws -> AuthMode {
    switch authKind {
    case .apiKey:
      let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !key.isEmpty else { throw DemoError.missingAPIKey }
      return .apiKey(key)
    case .proxied:
      // Validate URL first so we don't build a half-configured mode.
      _ = try baseURL()
      var headers: [String: String] = [:]
      let token = proxyAppToken.trimmingCharacters(in: .whitespacesAndNewlines)
      if !token.isEmpty {
        headers["X-App-Token"] = token
      }
      return .proxied(headers: headers)
    }
  }

  func baseURL() throws -> URL {
    switch authKind {
    case .apiKey:
      return OpenRouterLanguageModel.defaultBaseURL
    case .proxied:
      let raw = proxyBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
      guard let url = URL(string: raw), !raw.isEmpty else {
        throw DemoError.invalidProxyURL
      }
      guard Self.isAllowedBaseURL(url) else {
        throw DemoError.insecureProxyURL
      }
      return url
    }
  }

  /// HTTPS required; plain HTTP only for loopback (local proxy development).
  static func isAllowedBaseURL(_ url: URL) -> Bool {
    EndpointPolicy.isAllowedProxyURL(url)
  }

  func plugins() -> [OpenRouterPlugin] {
    var list: [OpenRouterPlugin] = []
    if enableWebPlugin {
      list.append(.web(maxResults: webMaxResults))
    }
    if enableFileParser {
      list.append(.fileParser)
    }
    if enableResponseHealing {
      list.append(.responseHealing)
    }
    if enableContextCompression {
      list.append(.contextCompression)
    }
    return list
  }

  func providerPreferences() -> ProviderPreferences? {
    let hasAny =
      preferZDR
      || denyDataCollection
      || !allowFallbacks
      || providerSort != nil
    guard hasAny else { return nil }
    return ProviderPreferences(
      allowFallbacks: allowFallbacks,
      dataCollection: denyDataCollection ? .deny : nil,
      zdr: preferZDR ? true : nil,
      sort: providerSort
    )
  }

  func fallbackModels() -> [String] {
    fallbackModelsCSV
      .split(separator: ",")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }

  var activeModel: OpenRouterModel {
    selectedModel ?? OpenRouterModel(id: handTypedModelID)
  }
}

enum DemoError: Error, LocalizedError {
  case missingAPIKey
  case invalidProxyURL
  case insecureProxyURL
  case noModelSelected

  var errorDescription: String? {
    switch self {
    case .missingAPIKey:
      "Add an OpenRouter API key in Settings (or switch to Proxied auth)."
    case .invalidProxyURL:
      "Proxy base URL is invalid."
    case .insecureProxyURL:
      "Proxy URL must use HTTPS (or http://localhost / 127.0.0.1 for local relays only)."
    case .noModelSelected:
      "Select a catalog model or enter a model id."
    }
  }
}
