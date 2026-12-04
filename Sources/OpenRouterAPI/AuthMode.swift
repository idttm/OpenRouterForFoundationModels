import Foundation

/// Identifies the credential a request carries. `Hashable` so the framework can
/// cache one executor per unique `(model, auth)` pair.
///
/// One type for both paths: a `LanguageModelSession` (through
/// `OpenRouterLanguageModel` and `OpenRouterModelCatalog`) and a plain
/// ``OpenRouterClient``, under one endpoint rule:
///
/// - ``apiKey(_:)`` is sent only to OpenRouter's own host
///   (`openrouter.ai`, `www.openrouter.ai`) over HTTPS;
/// - ``proxied(headers:)`` is the relay mode: the package sends no key, only
///   the relay's own headers, to any HTTPS host or to plain HTTP on a
///   loopback address (`localhost`, `127.0.0.1`, `::1`).
///
/// Equality compares full credential material (required for executor cache).
/// ``description``, ``debugDescription`` and the mirror `dump` and debuggers
/// read never contain the key or a header value.
public enum AuthMode: Hashable, Sendable {
  /// Developer-supplied OpenRouter API key. Bundled keys are extractable from a
  /// shipping app; for production, use ``proxied(headers:)``.
  ///
  /// Must be paired with an OpenRouter host `baseURL` over HTTPS.
  case apiKey(String)

  /// Route requests through a developer-run relay that adds the real
  /// credential server-side. `baseURL` points at the relay; `headers` (the
  /// relay's own, a session token for example) are sent on every request with
  /// control characters removed and without the names the package manages
  /// (`Authorization`, `Cookie`, `Host`, `Content-Type`, `User-Agent`,
  /// hop-by-hop fields).
  case proxied(headers: [String: String])

  /// No credential and no headers: ``proxied(headers:)`` with none, under the
  /// same base-URL rule.
  public static var none: AuthMode { .proxied(headers: [:]) }
}

extension AuthMode: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  public var description: String { debugDescription }

  public var debugDescription: String {
    switch self {
    case .apiKey(let key):
      return "AuthMode.apiKey(\(Self.redactSecret(key)))"
    case .proxied(let headers):
      let names = headers.keys.sorted().joined(separator: ", ")
      return "AuthMode.proxied(headerNames: [\(names)])"
    }
  }

  /// What `dump` and debuggers show: the mode and header names only.
  public var customMirror: Mirror {
    switch self {
    case .apiKey(let key):
      return Mirror(self, children: ["apiKey": Self.redactSecret(key)], displayStyle: .enum)
    case .proxied(let headers):
      return Mirror(
        self, children: ["proxiedHeaderNames": headers.keys.sorted()], displayStyle: .enum)
    }
  }

  /// Whether this mode embeds a client-held secret (API key).
  public var embedsClientSecret: Bool {
    switch self {
    case .apiKey(let key): !key.isEmpty
    case .proxied: false
    }
  }

  /// Headers safe to send when using ``proxied`` (protected names stripped).
  public var sanitizedProxyHeaders: [String: String] {
    switch self {
    case .apiKey:
      return [:]
    case .proxied(let headers):
      return HeaderSanitizer.sanitize(headers)
    }
  }

  /// Whether requests in this mode carry an API key from the package, so the
  /// key rule of the endpoint check applies. An empty key still counts: it is
  /// refused for a non-OpenRouter host like any other key.
  package var sendsKey: Bool {
    if case .apiKey = self { return true }
    return false
  }

  private static func redactSecret(_ value: String) -> String {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "<empty>" }
    return "<redacted \(trimmed.count) chars>"
  }
}
