import Foundation

/// An OpenRouter failure as ``OpenRouterClient`` reports it: an HTTP error
/// (its body's `error` envelope and `Retry-After` / `X-RateLimit-Reset`
/// headers), or an `error` object inside a 200 body (top level or on a
/// choice) or a stream.
///
/// ``OpenRouterClient/decodeResponse(_:statusCode:headers:)`` throws the same
/// value for a reply the host fetched itself.
public struct OpenRouterAPIError: Error, Sendable, Hashable, Codable {
  public enum Kind: String, Sendable, Hashable, Codable {
    case invalidRequest = "invalid_request_error"
    case authentication = "authentication_error"
    case permission = "permission_error"
    case notFound = "not_found_error"
    case rateLimit = "rate_limit_error"
    case insufficientCredits = "insufficient_quota"
    case paymentRequired = "payment_required"
    case contextLength = "context_length_exceeded"
    /// HTTP 408 / a timeout code: the request or provider timed out.
    case timeout = "timeout"
    /// The response was stopped by a content filter / guardrail.
    case contentFilter = "content_filter"
    case api = "api_error"
    case other
  }

  public var kind: Kind
  public var message: String
  /// The HTTP status; `nil` for an error inside a 200 body or a stream.
  public var statusCode: Int?
  /// Provider/OpenRouter error code. This is deliberately separate from
  /// `statusCode`: an error in a 200 body may carry a numeric code without
  /// having an HTTP status at all.
  public var code: String?
  /// The error's `metadata` as text values (nested values as JSON text):
  /// `provider_name`, the provider's `raw` error, moderation reasons.
  public var metadata: [String: String]?
  /// When the server says the request may be retried (`Retry-After` or
  /// `X-RateLimit-Reset`), resolved to an absolute date at receipt.
  public var resetDate: Date?
  /// The `Retry-After` header as sent, in seconds, when it was a number.
  public var retryAfterSeconds: Double?
  /// HTTP attempts ``OpenRouterClient`` made before this error surfaced, when
  /// its ``OpenRouterClient/Configuration/retryPolicy`` allows retries;
  /// `nil` otherwise.
  public var attempts: Int?

  public init(
    kind: Kind,
    message: String,
    statusCode: Int? = nil,
    metadata: [String: String]? = nil,
    code: String? = nil
  ) {
    self.kind = kind
    self.message = message
    self.statusCode = statusCode
    self.code = code
    self.metadata = metadata
  }

  /// Creates an error from an OpenRouter/Provider code without treating that
  /// code as an HTTP status. This is used for HTTP 200 streams which report a
  /// failure in the response envelope.
  package init(
    message: String,
    code: String? = nil,
    statusCode: Int? = nil,
    metadata: [String: String]? = nil
  ) {
    self.kind = Self.classify(statusCode: statusCode, message: message, code: code)
    self.message = message
    self.statusCode = statusCode
    self.code = code
    self.metadata = metadata
  }

  package init(statusCode: Int, body: Data) {
    self.statusCode = statusCode
    if let envelope = try? JSONDecoder().decode(OpenRouterErrorEnvelope.self, from: body),
      let error = envelope.error
    {
      self.message = error.message ?? "HTTP \(statusCode)"
      self.code = error.code?.text
      self.metadata = error.metadata?.stringMap
      self.kind = Self.classify(
        statusCode: statusCode,
        message: self.message,
        code: self.code
      )
    } else if let text = String(data: body, encoding: .utf8), !text.isEmpty {
      // Keep useful plain-text server responses, but do not expose an
      // otherwise undecodable JSON body as the error message.
      if let value = try? JSONDecoder().decode(JSONValue.self, from: body) {
        if case .string(let string) = value {
          self.message = string
        } else {
          self.message = "HTTP \(statusCode)"
        }
      } else {
        self.message = text
      }
      self.kind = Self.classify(statusCode: statusCode, message: self.message, code: nil)
      self.code = nil
      self.metadata = nil
    } else {
      self.message = "HTTP \(statusCode)"
      self.kind = Self.classify(statusCode: statusCode, message: self.message, code: nil)
      self.code = nil
      self.metadata = nil
    }
  }

  private static func classify(statusCode: Int?, message: String, code: String?) -> Kind {
    if let code {
      switch code.trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()
        .replacingOccurrences(of: "-", with: "_")
      {
      case "invalid_api_key", "invalid_api_key_error", "authentication_error",
        "unauthorized", "unauthorized_error":
        return .authentication
      case "permission_error", "forbidden", "forbidden_error":
        return .permission
      case "not_found", "not_found_error":
        return .notFound
      case "rate_limit", "rate_limit_error", "rate_limit_exceeded", "rate_limited",
        "too_many_requests":
        return .rateLimit
      case "insufficient_quota", "insufficient_credits":
        return .insufficientCredits
      case "payment_required", "payment_required_error":
        return .paymentRequired
      case "context_length_exceeded", "context_length_error",
        "maximum_context_length_exceeded":
        return .contextLength
      case "timeout", "request_timeout", "timed_out", "gateway_timeout":
        return .timeout
      case "content_filter", "content_filtered", "moderation", "flagged":
        return .contentFilter
      case "invalid_request", "invalid_request_error", "bad_request", "bad_request_error":
        return .invalidRequest
      case "api_error", "internal_server_error", "provider_error", "server_error":
        return .api
      default:
        // Some providers send a numeric error code in the JSON envelope. It
        // can inform classification, but it is never copied into statusCode.
        if let numericCode = Int(code) {
          switch numericCode {
          case 400: return .invalidRequest
          case 401: return .authentication
          case 402: return .insufficientCredits
          case 403: return .permission
          case 404: return .notFound
          case 408: return .timeout
          case 429: return .rateLimit
          case 500...599: return .api
          default: break
          }
        }
      }
    }

    let lower = message.lowercased()
    if statusCode == 401 || lower.contains("api key") || lower.contains("unauthorized") {
      return .authentication
    }
    if statusCode == 403 { return .permission }
    if statusCode == 404 { return .notFound }
    if statusCode == 408 { return .timeout }
    if statusCode == 429 { return .rateLimit }
    if statusCode == 402 || lower.contains("credit") || lower.contains("quota") {
      return .insufficientCredits
    }
    if lower.contains("context") || lower.contains("maximum context") || lower.contains("too long") {
      return .contextLength
    }
    if statusCode == 400 { return .invalidRequest }
    if let statusCode, (500...599).contains(statusCode) { return .api }
    return .other
  }
}

// MARK: - Retry-After

extension OpenRouterAPIError {
  /// Reads `Retry-After` (seconds or an HTTP date), else `X-RateLimit-Reset`
  /// (epoch seconds or milliseconds), relative to `now`.
  package mutating func applyRetryHeaders(from response: HTTPURLResponse, now: Date = Date()) {
    if let raw = response.value(forHTTPHeaderField: "Retry-After")?
      .trimmingCharacters(in: .whitespaces), !raw.isEmpty
    {
      if let seconds = Double(raw), seconds.isFinite, seconds >= 0 {
        retryAfterSeconds = seconds
        resetDate = now.addingTimeInterval(seconds)
        return
      }
      if let date = Self.httpDate(raw) {
        resetDate = date
        return
      }
    }
    if let raw = response.value(forHTTPHeaderField: "X-RateLimit-Reset")?
      .trimmingCharacters(in: .whitespaces),
      let value = Double(raw), value.isFinite, value > 0
    {
      // Milliseconds since 1970 when it is too large to be seconds.
      let seconds = value > 100_000_000_000 ? value / 1000 : value
      resetDate = Date(timeIntervalSince1970: seconds)
    }
  }

  private static func httpDate(_ raw: String) -> Date? {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "GMT")
    formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
    return formatter.date(from: raw)
  }
}

extension OpenRouterAPIError: LocalizedError {
  public var errorDescription: String? {
    var parts = [message]
    if let statusCode { parts.append("(HTTP \(statusCode))") }
    return parts.joined(separator: " ")
  }
}

// MARK: - Details

extension OpenRouterAPIError {
  /// `metadata.provider_name`: the provider that failed, when OpenRouter
  /// names one.
  public var providerName: String? { metadata?["provider_name"] }

  /// The model's context window in tokens, read from a context-length
  /// error's message ("maximum context length is 128000 tokens"); `nil` when
  /// the message does not say it. Parsed from text, so a reworded message
  /// gives `nil`, never a wrong number: a whole number, plain (`128000`) or
  /// grouped in threes by one separator (`128,000`, `128 000`, `128_000`);
  /// any other form (`128.000`, `1,28,000`) is `nil`, never a part of it.
  public var contextWindow: Int? {
    let number = Self.wholeNumber
    return Self.firstInteger(
      in: message,
      patterns: [
        #"maximum context length is "# + number,
        #"context length of "# + number,
        #"context window of "# + number,
        #"context window is "# + number,
      ]
    )
  }

  /// The tokens the request needed, read from a context-length error's
  /// message ("you requested about 130,000 tokens"), read like
  /// ``contextWindow``; `nil` when the message
  /// does not say it, or when the error is not about the context length
  /// (``kind`` is not ``Kind/contextLength`` and the message states no
  /// context window).
  public var contextTokenCount: Int? {
    guard kind == .contextLength || contextWindow != nil else { return nil }
    let number = Self.wholeNumber
    return Self.firstInteger(
      in: message,
      patterns: [
        #"requested (?:about )?"# + number + #" tokens"#,
        #"resulted in "# + number + #" tokens"#,
        number + #" tokens in the messages"#,
        #"input of "# + number + #" tokens"#,
      ]
    )
  }

  /// A whole number as group 1: plain digits, or groups of three after one
  /// to three digits joined by one separator used throughout (a comma, a
  /// space, a no-break space, a narrow no-break space or an underscore). A
  /// digit, or a separator followed by a digit, on either side means a form
  /// this parser does not know: no match, rather than a part of the number.
  private static let wholeNumber =
    #"(?<!\d)(?<!\d[.,_ \u00A0\u202F])((?:\d{1,3}([,_ \u00A0\u202F])\d{3}(?:\2\d{3})*)|\d+)(?![\d])(?![.,_ \u00A0\u202F]\d)"#

  private static func firstInteger(in text: String, patterns: [String]) -> Int? {
    let range = NSRange(text.startIndex..<text.endIndex, in: text)
    for pattern in patterns {
      guard
        let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
        let match = expression.firstMatch(in: text, range: range),
        match.numberOfRanges > 1,
        let group = Range(match.range(at: 1), in: text),
        let value = Int(text[group].filter(\.isNumber))
      else { continue }
      return value
    }
    return nil
  }
}

// MARK: - Wire envelopes

private struct OpenRouterErrorEnvelope: Decodable {
  var error: Payload?

  struct Payload: Decodable {
    var message: String?
    var code: ErrorCodeValue?
    var metadata: JSONValue?
  }
}

/// OpenRouter documents both numeric and symbolic error codes. Keep the
/// decoded value as text so it can be retained without conflating it with an
/// HTTP response status.
private struct ErrorCodeValue: Decodable {
  var text: String

  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let value = try? container.decode(String.self) {
      text = value
    } else if let value = try? container.decode(Int.self) {
      text = String(value)
    } else {
      throw DecodingError.typeMismatch(
        String.self,
        .init(codingPath: decoder.codingPath, debugDescription: "Expected a string or integer error code")
      )
    }
  }
}

extension JSONValue {
  /// Flattens an object to text values (nested values as JSON text).
  package var stringMap: [String: String]? {
    guard case .object(let dict) = self else { return nil }
    var out: [String: String] = [:]
    for (k, v) in dict {
      switch v {
      case .string(let s): out[k] = s
      case .number(let n): out[k] = String(n)
      case .bool(let b): out[k] = String(b)
      default: out[k] = v.jsonText
      }
    }
    return out
  }
}
