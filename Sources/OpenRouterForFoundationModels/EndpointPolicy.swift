import Foundation
import OpenRouterAPI

/// Shared security policy for `baseURL` selection and proxy header maps.
///
/// Used by the executor and the catalog so API keys never leave for untrusted
/// hosts and untrusted header maps cannot overwrite security-critical fields.
/// ``OpenRouterClient`` applies the same rule to its own requests.
public enum EndpointPolicy: Sendable {
  /// Hosts allowed when using ``AuthMode/apiKey`` (key leaves the device).
  public static let trustedAPIKeyHosts: Set<String> = EndpointRule.trustedAPIKeyHosts

  /// Header names that must never be set by ``AuthMode/proxied`` maps.
  ///
  /// Matches the client-side blocked set (auth, hop-by-hop, content-type, user-agent).
  public static let protectedHeaderNames: Set<String> = HeaderSanitizer.blockedNames

  /// Validate `baseURL` for the given auth mode.
  public static func validateBaseURL(_ url: URL, for auth: AuthMode) throws {
    guard let violation = EndpointRule.violation(of: url, sendsKey: auth.sendsKey) else {
      return
    }
    switch violation {
    case .missingSchemeOrHost:
      throw OpenRouterError.invalidEndpoint("baseURL must include scheme and host.")
    case .embeddedCredentials:
      throw OpenRouterError.invalidEndpoint("baseURL must not include embedded credentials.")
    case .keyRequiresHTTPS:
      throw OpenRouterError.invalidEndpoint(
        "API key auth requires HTTPS baseURL (openrouter.ai)."
      )
    case .keyRequiresOpenRouterHost:
      throw OpenRouterError.invalidEndpoint(
        "API key auth only allows openrouter.ai hosts; use AuthMode.proxied for custom bases."
      )
    case .relayRequiresHTTPSOrLoopback:
      throw OpenRouterError.invalidEndpoint(
        "Proxy baseURL must use HTTPS (or http://localhost / 127.0.0.1 / ::1 for local relays)."
      )
    }
  }

  /// HTTPS anywhere, or HTTP only for loopback (local relay development).
  public static func isAllowedProxyURL(_ url: URL) -> Bool {
    EndpointRule.isAllowedRelayURL(url)
  }

  /// Filter proxy headers: strip CR/LF, drop protected / hop-by-hop fields.
  public static func sanitizeProxyHeaders(_ headers: [String: String]) -> [String: String] {
    HeaderSanitizer.sanitize(headers)
  }
}
