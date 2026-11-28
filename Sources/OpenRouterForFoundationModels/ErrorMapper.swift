import Foundation
import FoundationModels
import OpenRouterAPI

// MARK: - Public metadata on mapped errors

/// Keys of the `metadata` this package attaches to every `LanguageModelError`
/// it throws, so hosts can still classify a failure by its OpenRouter details.
///
/// ```swift
/// catch let error as LanguageModelError {
///   if error.openRouterStatusCode == 429 { … }
///   if case .http(let status, _)? = error.openRouterError { … }
/// }
/// ```
public enum OpenRouterErrorMetadata {
  /// The ``OpenRouterError`` the failure corresponds to (value type
  /// `OpenRouterError`). Credentials, credits, 5xx and network failures are
  /// still thrown as `OpenRouterError` directly; this key covers the cases
  /// that became a `LanguageModelError`.
  public static let underlyingError = "openrouter.error"
  /// HTTP status (`Int`) when the failure came from an HTTP response, or the
  /// numeric error code of an in-stream error.
  public static let statusCode = "openrouter.status_code"
  /// OpenRouter / provider error code as text (`String`), when present.
  public static let errorCode = "openrouter.error_code"
  /// `Retry-After` in seconds (`Double`) when the header was numeric.
  public static let retryAfterSeconds = "openrouter.retry_after_seconds"
  /// Moderation reasons (`String`, as sent) for a guardrail violation.
  public static let moderationReasons = "openrouter.moderation_reasons"
  /// Provider that produced the failure (`String`), when reported.
  public static let providerName = "openrouter.provider_name"
  /// HTTP attempts made before the failure surfaced (`Int`), present only
  /// when the request was retried (see ``OpenRouterRetryPolicy``).
  public static let attempts = "openrouter.attempts"
}

extension LanguageModelError {
  /// The ``OpenRouterError`` behind this error, when this package threw it.
  public var openRouterError: OpenRouterError? {
    openRouterMetadata[OpenRouterErrorMetadata.underlyingError] as? OpenRouterError
  }

  /// The HTTP status (or numeric stream error code) behind this error, when
  /// this package threw it.
  public var openRouterStatusCode: Int? {
    openRouterMetadata[OpenRouterErrorMetadata.statusCode] as? Int
  }

  /// The metadata dictionary carried by whichever case this is.
  var openRouterMetadata: [String: any Sendable] {
    switch self {
    case .contextSizeExceeded(let value): value.metadata
    case .rateLimited(let value): value.metadata
    case .guardrailViolation(let value): value.metadata
    case .refusal(let value): value.metadata
    case .unsupportedCapability(let value): value.metadata
    case .unsupportedTranscriptContent(let value): value.metadata
    case .unsupportedGenerationGuide(let value): value.metadata
    case .unsupportedLanguageOrLocale(let value): value.metadata
    case .timeout(let value): value.metadata
    @unknown default: [:]
    }
  }
}

// MARK: - Mapping

/// Maps transport / OpenRouter failures onto public error types
/// (`OpenRouterError` / `LanguageModelError`). Never surfaces package-internal `APIError`.
///
/// FoundationModels cases are used wherever the SDK has one:
/// - capability gates → `.unsupportedCapability` (thrown by the request builder)
/// - `finish_reason: content_filter`, 403 moderation → `.guardrailViolation`
/// - 429 → `.rateLimited` with `resetDate` from `Retry-After`
/// - 408 / timeouts → `.timeout`
/// - context overflow → `.contextSizeExceeded`
///
/// Everything else stays an ``OpenRouterError`` (credentials, credits, 5xx,
/// network, endpoint policy). Mapped errors carry the corresponding
/// ``OpenRouterError`` and HTTP details in their metadata
/// (``OpenRouterErrorMetadata``).
enum ErrorMapper {
  /// Map any thrown error from the executor path into a public type.
  static func map(_ error: any Error) -> any Error {
    switch error {
    case is CancellationError:
      return error
    case is LanguageModelError:
      // Already public (e.g. unsupportedCapability from RequestBuilder).
      return error
    case let openRouter as OpenRouterError:
      return openRouter
    case let api as APIError:
      return map(api)
    case let url as URLError:
      return map(url)
    default:
      return OpenRouterError.upstream(
        message: OpenRouterError.sanitize(error.localizedDescription)
      )
    }
  }

  /// Maps a failure that surfaced after `attempts` HTTP attempts; a mapped
  /// `LanguageModelError` records the count under ``OpenRouterErrorMetadata/attempts``.
  static func map(_ error: any Error, attempts: Int) -> any Error {
    let mapped = map(error)
    guard attempts > 1, let model = mapped as? LanguageModelError else { return mapped }
    switch model {
    case .rateLimited(var value):
      value.metadata[OpenRouterErrorMetadata.attempts] = attempts
      return LanguageModelError.rateLimited(value)
    case .timeout(var value):
      value.metadata[OpenRouterErrorMetadata.attempts] = attempts
      return LanguageModelError.timeout(value)
    case .guardrailViolation(var value):
      value.metadata[OpenRouterErrorMetadata.attempts] = attempts
      return LanguageModelError.guardrailViolation(value)
    case .contextSizeExceeded(var value):
      value.metadata[OpenRouterErrorMetadata.attempts] = attempts
      return LanguageModelError.contextSizeExceeded(value)
    default:
      return model
    }
  }

  /// A capability gate failure, as the SDK's own error.
  static func unsupported(
    _ capability: LanguageModelCapabilities.Capability,
    _ detail: String
  ) -> LanguageModelError {
    .unsupportedCapability(
      .init(
        capability: capability,
        debugDescription: detail,
        metadata: [
          OpenRouterErrorMetadata.underlyingError: OpenRouterError.unsupportedCapability(detail)
        ]
      )
    )
  }

  /// Transcript content this package cannot send, as the SDK's own error.
  static func unsupportedTranscriptContent(
    _ entries: [Transcript.Entry],
    _ detail: String
  ) -> LanguageModelError {
    .unsupportedTranscriptContent(
      .init(
        unsupportedContent: entries,
        debugDescription: detail,
        metadata: [
          OpenRouterErrorMetadata.underlyingError: OpenRouterError.unsupportedCapability(detail)
        ]
      )
    )
  }

  /// Map a classified OpenRouter / HTTP `APIError`.
  static func map(_ error: APIError) -> any Error {
    let detail = OpenRouterError.sanitize(error.message)
    let httpStatus = error.statusCode ?? 0
    let safeDetail = detail.isEmpty ? "Request failed" : detail
    let legacy = legacyError(for: error, detail: detail, safeDetail: safeDetail, status: httpStatus)
    let lower = detail.lowercased()

    if isModeration(error) {
      var metadata = baseMetadata(error, legacy: legacy)
      if let reasons = error.metadata?["reasons"], !reasons.isEmpty {
        metadata[OpenRouterErrorMetadata.moderationReasons] = reasons
      }
      return LanguageModelError.guardrailViolation(
        .init(debugDescription: safeDetail, metadata: metadata)
      )
    }

    switch error.kind {
    case .rateLimit:
      var metadata = baseMetadata(error, legacy: legacy)
      if let seconds = error.retryAfterSeconds {
        metadata[OpenRouterErrorMetadata.retryAfterSeconds] = seconds
      }
      return LanguageModelError.rateLimited(
        .init(resetDate: error.resetDate, debugDescription: detail, metadata: metadata)
      )

    case .contextLength:
      return contextSizeExceeded(error, detail: detail, legacy: legacy)

    case .invalidRequest
    where !isEmptyStreamMessage(lower) && !lower.contains("fallback") && lower.contains("context"):
      return contextSizeExceeded(error, detail: detail, legacy: legacy)

    case .timeout:
      return LanguageModelError.timeout(
        .init(debugDescription: safeDetail, metadata: baseMetadata(error, legacy: legacy))
      )

    case .contentFilter:
      return LanguageModelError.guardrailViolation(
        .init(debugDescription: safeDetail, metadata: baseMetadata(error, legacy: legacy))
      )

    case .authentication, .insufficientCredits, .paymentRequired, .notFound,
      .permission, .invalidRequest, .api, .other:
      return legacy
    }
  }

  // MARK: - Private

  private static func contextSizeExceeded(
    _ error: APIError,
    detail: String,
    legacy: OpenRouterError
  ) -> LanguageModelError {
    var exceeded = LanguageModelError.ContextSizeExceeded(
      contextSize: 0,
      tokenCount: 0,
      debugDescription: detail
    )
    // The 27.x SDK initializer drops its `metadata:` argument (measured: the
    // value reads back empty); assigning the property afterwards keeps it.
    exceeded.metadata = baseMetadata(error, legacy: legacy)
    return .contextSizeExceeded(exceeded)
  }

  /// The `OpenRouterError` a failure maps to when it is not a FoundationModels
  /// case (and the value carried in a mapped error's metadata when it is).
  private static func legacyError(
    for error: APIError,
    detail: String,
    safeDetail: String,
    status: Int
  ) -> OpenRouterError {
    switch error.kind {
    case .authentication:
      return .missingOrInvalidCredential
    case .insufficientCredits, .paymentRequired:
      return .insufficientCredits
    case .notFound:
      return .notFound(message: detail)
    case .permission:
      return .permission(message: detail)
    case .invalidRequest:
      let lower = detail.lowercased()
      if isEmptyStreamMessage(lower) { return .emptyStream }
      if lower.contains("fallback") { return .fallbacksExhausted(message: detail) }
      return generic(detail: safeDetail, status: status)
    case .rateLimit, .contextLength, .timeout, .contentFilter, .api, .other:
      return generic(detail: safeDetail, status: status)
    }
  }

  private static func generic(detail: String, status: Int) -> OpenRouterError {
    if isEmptyStreamMessage(detail.lowercased()) {
      return .emptyStream
    }
    if status > 0 {
      return .http(status: status, message: detail)
    }
    return .upstream(message: detail)
  }

  private static func baseMetadata(
    _ error: APIError,
    legacy: OpenRouterError
  ) -> [String: any Sendable] {
    var metadata: [String: any Sendable] = [OpenRouterErrorMetadata.underlyingError: legacy]
    if let status = error.statusCode ?? numericCode(error.code) {
      metadata[OpenRouterErrorMetadata.statusCode] = status
    }
    if let code = error.code, !code.isEmpty {
      metadata[OpenRouterErrorMetadata.errorCode] = code
    }
    if let provider = error.metadata?["provider_name"], !provider.isEmpty {
      metadata[OpenRouterErrorMetadata.providerName] = provider
    }
    return metadata
  }

  /// OpenRouter's moderation 403 carries `reasons` / `flagged_input` metadata.
  private static func isModeration(_ error: APIError) -> Bool {
    guard error.kind == .permission || error.statusCode == 403 else { return false }
    if let metadata = error.metadata,
      metadata["reasons"] != nil || metadata["flagged_input"] != nil
    {
      return true
    }
    let lower = error.message.lowercased()
    return lower.contains("moderation") || lower.contains("flagged")
  }

  private static func numericCode(_ code: String?) -> Int? {
    guard let code, let value = Int(code), (100...599).contains(value) else { return nil }
    return value
  }

  private static func map(_ error: URLError) -> any Error {
    switch error.code {
    case .timedOut:
      let detail = OpenRouterError.sanitize(error.localizedDescription)
      return LanguageModelError.timeout(
        .init(
          debugDescription: detail,
          metadata: [OpenRouterErrorMetadata.underlyingError: OpenRouterError.upstream(message: detail)]
        )
      )
    case .cancelled:
      return CancellationError()
    default:
      return OpenRouterError.upstream(
        message: OpenRouterError.sanitize(error.localizedDescription)
      )
    }
  }

  private static func isEmptyStreamMessage(_ lower: String) -> Bool {
    lower.contains("without any decodable")
      || lower.contains("empty stream")
      || lower.contains("too many consecutive malformed")
  }
}
