import Foundation

/// OpenRouter-specific errors that do not map cleanly onto Foundation Models
/// `LanguageModelError` cases. Apps should only see this type (or
/// `LanguageModelError`) — never package-internal `APIError`.
///
/// When a failure is thrown as a `LanguageModelError` (rate limit, timeout,
/// guardrail, context size, unsupported capability), the matching value of
/// this type is still available as `error.openRouterError` (see
/// ``OpenRouterErrorMetadata``).
public enum OpenRouterError: Error, Sendable, Equatable {
  /// API key missing or rejected.
  case missingOrInvalidCredential
  /// Account has no credits / payment required.
  case insufficientCredits
  /// All models in a fallback chain failed.
  case fallbacksExhausted(message: String)
  /// A request option the model or OpenRouter cannot take (e.g. a sampling
  /// seed outside the signed 64-bit range). Capability gates (tools, images,
  /// structured output, reasoning) throw `LanguageModelError.unsupportedCapability`
  /// and carry this case in their metadata.
  case unsupportedCapability(String)
  /// Base URL / auth combination is not allowed.
  case invalidEndpoint(String)
  /// HTTP failure with status (user-safe message; no raw secrets).
  case http(status: Int, message: String)
  /// Stream finished without usable content (malformed SSE / empty body).
  case emptyStream
  /// Resource missing (404).
  case notFound(message: String)
  /// Permission denied (403).
  case permission(message: String)
  /// Generic upstream failure with a message.
  case upstream(message: String)
}

extension OpenRouterError: LocalizedError {
  public var errorDescription: String? {
    switch self {
    case .missingOrInvalidCredential:
      return "OpenRouter API key is missing or invalid."
    case .insufficientCredits:
      return "OpenRouter account has insufficient credits."
    case .fallbacksExhausted(let message):
      return "All fallback models failed: \(Self.sanitize(message))"
    case .unsupportedCapability(let detail):
      return "Unsupported capability: \(detail)"
    case .invalidEndpoint(let detail):
      return "Invalid endpoint: \(detail)"
    case .http(let status, let message):
      return "\(Self.sanitize(message)) (HTTP \(status))"
    case .emptyStream:
      return "Model stream ended without content (empty or undecodable response)."
    case .notFound(let message):
      return Self.sanitize(message)
    case .permission(let message):
      return Self.sanitize(message)
    case .upstream(let message):
      return Self.sanitize(message)
    }
  }

  /// Strip credential-shaped substrings from upstream text.
  public static func sanitize(_ message: String) -> String {
    var s = message
    let patterns = [
      #"(?i)sk-or-[a-z0-9_-]+"#,
      #"(?i)sk-[a-z0-9]{10,}"#,
      #"(?i)bearer\s+[a-z0-9._\-]+"#,
      #"(?i)x-app-token\s*[:=]\s*\S+"#,
    ]
    for p in patterns {
      if let re = try? NSRegularExpression(pattern: p) {
        let range = NSRange(s.startIndex..<s.endIndex, in: s)
        s = re.stringByReplacingMatches(in: s, range: range, withTemplate: "<redacted>")
      }
    }
    return s
  }
}
