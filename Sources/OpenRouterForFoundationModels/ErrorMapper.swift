import Foundation
import FoundationModels
import OpenRouterAPI

/// Maps transport / OpenRouter failures onto public error types
/// (`OpenRouterError` / `LanguageModelError`). Never surfaces package-internal `APIError`.
enum ErrorMapper {
  /// Map any thrown error from the executor path into a public type.
  static func map(_ error: any Error) -> any Error {
    switch error {
    case is CancellationError:
      return error
    case is LanguageModelError:
      // Already public (e.g. unsupportedGenerationGuide from RequestBuilder).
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

  /// Map a classified OpenRouter / HTTP `APIError`.
  static func map(_ error: APIError) -> any Error {
    let detail = OpenRouterError.sanitize(error.message)
    let status = error.statusCode ?? 0
    let safeDetail = detail.isEmpty ? "Request failed" : detail

    switch error.kind {
    case .rateLimit:
      return LanguageModelError.rateLimited(
        .init(resetDate: nil, debugDescription: detail)
      )

    case .contextLength:
      return LanguageModelError.contextSizeExceeded(
        .init(contextSize: 0, tokenCount: 0, debugDescription: detail)
      )

    case .authentication:
      return OpenRouterError.missingOrInvalidCredential

    case .insufficientCredits, .paymentRequired:
      return OpenRouterError.insufficientCredits

    case .notFound:
      return OpenRouterError.notFound(message: detail)

    case .permission:
      return OpenRouterError.permission(message: detail)

    case .invalidRequest:
      return mapInvalidRequest(detail: detail, status: status)

    case .api, .other:
      return mapGeneric(detail: safeDetail, status: status)
    }
  }

  // MARK: - Private

  private static func map(_ error: URLError) -> any Error {
    switch error.code {
    case .timedOut:
      return LanguageModelError.timeout(
        .init(debugDescription: error.localizedDescription)
      )
    case .cancelled:
      return CancellationError()
    default:
      return OpenRouterError.upstream(
        message: OpenRouterError.sanitize(error.localizedDescription)
      )
    }
  }

  private static func mapInvalidRequest(detail: String, status: Int) -> any Error {
    let lower = detail.lowercased()
    if isEmptyStreamMessage(lower) {
      return OpenRouterError.emptyStream
    }
    if lower.contains("fallback") {
      return OpenRouterError.fallbacksExhausted(message: detail)
    }
    if lower.contains("context") {
      return LanguageModelError.contextSizeExceeded(
        .init(contextSize: 0, tokenCount: 0, debugDescription: detail)
      )
    }
    return mapGeneric(detail: detail.isEmpty ? "Request failed" : detail, status: status)
  }

  private static func mapGeneric(detail: String, status: Int) -> any Error {
    if isEmptyStreamMessage(detail.lowercased()) {
      return OpenRouterError.emptyStream
    }
    if status > 0 {
      return OpenRouterError.http(status: status, message: detail)
    }
    return OpenRouterError.upstream(message: detail)
  }

  private static func isEmptyStreamMessage(_ lower: String) -> Bool {
    lower.contains("without any decodable")
      || lower.contains("empty stream")
      || lower.contains("too many consecutive malformed")
  }
}
