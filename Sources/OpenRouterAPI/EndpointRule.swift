import Foundation

/// Where a request may be sent: one rule for ``OpenRouterClient`` and the
/// Foundation Models session path (`EndpointPolicy` wraps it).
///
/// - An API key goes only to OpenRouter's own host, over HTTPS.
/// - Without a key (a relay that adds the credential itself), any HTTPS
///   host, or plain HTTP to a loopback address for local development.
/// - Never a URL with a user name or password in it.
package enum EndpointRule: Sendable {
  /// The hosts an API key may be sent to.
  package static let trustedAPIKeyHosts: Set<String> = [
    "openrouter.ai",
    "www.openrouter.ai",
  ]

  package enum Violation: Sendable, Hashable {
    case missingSchemeOrHost
    case embeddedCredentials
    case keyRequiresHTTPS
    case keyRequiresOpenRouterHost
    case relayRequiresHTTPSOrLoopback
  }

  /// The rule `url` breaks, or `nil` when a request may go there.
  ///
  /// - Parameter sendsKey: Whether the request carries an API key.
  package static func violation(of url: URL, sendsKey: Bool) -> Violation? {
    guard let scheme = url.scheme?.lowercased(), let host = url.host, !host.isEmpty else {
      return .missingSchemeOrHost
    }
    if url.user != nil || url.password != nil {
      return .embeddedCredentials
    }
    if sendsKey {
      guard scheme == "https" else { return .keyRequiresHTTPS }
      guard trustedAPIKeyHosts.contains(host.lowercased()) else {
        return .keyRequiresOpenRouterHost
      }
      return nil
    }
    return isAllowedRelayURL(url) ? nil : .relayRequiresHTTPSOrLoopback
  }

  /// HTTPS anywhere, or HTTP only for loopback (local relay development).
  package static func isAllowedRelayURL(_ url: URL) -> Bool {
    guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else {
      return false
    }
    switch scheme {
    case "https":
      return true
    case "http":
      return host == "localhost" || host == "127.0.0.1" || host == "::1"
    default:
      return false
    }
  }
}

/// A request ``OpenRouterClient`` refused to build because its configuration
/// breaks the endpoint rule: an API key bound for a host other than
/// OpenRouter's over HTTPS, a relay on plain HTTP to a non-loopback host, or a
/// base URL with embedded credentials. Nothing was sent.
public struct OpenRouterEndpointError: Error, Sendable, Hashable, LocalizedError {
  public var message: String

  public init(message: String) {
    self.message = message
  }

  public var errorDescription: String? { message }

  package init(_ violation: EndpointRule.Violation) {
    switch violation {
    case .missingSchemeOrHost:
      message = "baseURL must include a scheme and a host."
    case .embeddedCredentials:
      message = "baseURL must not include embedded credentials."
    case .keyRequiresHTTPS:
      message = "An API key is sent only over HTTPS to openrouter.ai."
    case .keyRequiresOpenRouterHost:
      message = "An API key is sent only to openrouter.ai; use AuthMode.proxied for a relay."
    case .relayRequiresHTTPSOrLoopback:
      message =
        "A relay baseURL must use HTTPS (or http://localhost / 127.0.0.1 / ::1 for local development)."
    }
  }
}
