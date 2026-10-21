import Foundation
import FoundationModels
import Testing

@testable import OpenRouterAPI
@testable import OpenRouterForFoundationModels

@Suite struct ErrorMapperTests {
  @Test func mapsRateLimitAndAuth() {
    var limited = APIError(kind: .rateLimit, message: "slow down", statusCode: 429)
    let reset = Date(timeIntervalSince1970: 2_000_000_000)
    limited.resetDate = reset
    limited.retryAfterSeconds = 12
    let rate = ErrorMapper.map(limited)
    guard case .rateLimited(let detail)? = rate as? LanguageModelError else {
      Issue.record("expected rateLimited, got \(rate)")
      return
    }
    #expect(detail.resetDate == reset)
    #expect(detail.metadata[OpenRouterErrorMetadata.retryAfterSeconds] as? Double == 12)
    #expect((rate as? LanguageModelError)?.openRouterStatusCode == 429)
    #expect((rate as? LanguageModelError)?.openRouterError == .http(status: 429, message: "slow down"))

    let auth = ErrorMapper.map(APIError(kind: .authentication, message: "nope", statusCode: 401))
    #expect(auth as? OpenRouterError == .missingOrInvalidCredential)
  }

  @Test func mapsCreditsAndFallbacks() {
    let credits = ErrorMapper.map(
      APIError(kind: .insufficientCredits, message: "pay", statusCode: 402)
    )
    #expect(credits as? OpenRouterError == .insufficientCredits)

    let fallbacks = ErrorMapper.map(
      APIError(kind: .invalidRequest, message: "All fallback models failed")
    )
    #expect(
      (fallbacks as? OpenRouterError)
        == .fallbacksExhausted(message: "All fallback models failed")
    )
  }

  @Test func mapsTimeout() {
    let mapped = ErrorMapper.map(URLError(.timedOut))
    guard case .timeout? = mapped as? LanguageModelError else {
      Issue.record("expected timeout, got \(mapped)")
      return
    }
    guard case .upstream? = (mapped as? LanguageModelError)?.openRouterError else {
      Issue.record("a network timeout keeps its OpenRouterError in the metadata")
      return
    }
  }

  @Test func maps408AndTimeoutCodesToTimeout() {
    let http = ErrorMapper.map(APIError(statusCode: 408, body: Data(#"{"error":{"message":"took too long"}}"#.utf8)))
    guard case .timeout(let detail)? = http as? LanguageModelError else {
      Issue.record("expected timeout, got \(http)")
      return
    }
    #expect(detail.metadata[OpenRouterErrorMetadata.statusCode] as? Int == 408)
    #expect((http as? LanguageModelError)?.openRouterError == .http(status: 408, message: "took too long"))

    let stream = ErrorMapper.map(APIError(message: "provider timed out", code: "timeout"))
    guard case .timeout? = stream as? LanguageModelError else {
      Issue.record("expected timeout, got \(stream)")
      return
    }
  }

  @Test func mapsContentFilterAndModerationToGuardrailViolation() {
    let filtered = ErrorMapper.map(APIError(kind: .contentFilter, message: "Response stopped by content filter."))
    guard case .guardrailViolation? = filtered as? LanguageModelError else {
      Issue.record("expected guardrailViolation, got \(filtered)")
      return
    }

    // In-stream moderation error: numeric code 403 plus moderation metadata.
    let moderated = ErrorMapper.map(
      APIError(message: "Input flagged", code: "403", metadata: ["reasons": #"["hate"]"#, "flagged_input": "x"])
    )
    guard case .guardrailViolation(let detail)? = moderated as? LanguageModelError else {
      Issue.record("expected guardrailViolation, got \(moderated)")
      return
    }
    #expect(detail.metadata[OpenRouterErrorMetadata.moderationReasons] as? String == #"["hate"]"#)
    #expect(detail.metadata[OpenRouterErrorMetadata.statusCode] as? Int == 403)
    #expect((moderated as? LanguageModelError)?.openRouterError == .permission(message: "Input flagged"))
  }

  @Test func capabilityGateIsAnUnsupportedCapabilityWithTheOpenRouterDetail() {
    let error = ErrorMapper.unsupported(.vision, "org/m does not advertise vision/image input.")
    guard case .unsupportedCapability(let detail) = error else {
      Issue.record("expected unsupportedCapability, got \(error)")
      return
    }
    #expect(detail.capability == .vision)
    #expect(error.openRouterError == .unsupportedCapability("org/m does not advertise vision/image input."))
    #expect(ErrorMapper.map(error) is LanguageModelError)
  }

  @Test func contextOverflowKeepsItsOpenRouterDetail() {
    let mapped = ErrorMapper.map(
      APIError(kind: .contextLength, message: "maximum context length exceeded", statusCode: 400)
    )
    guard case .contextSizeExceeded? = mapped as? LanguageModelError else {
      Issue.record("expected contextSizeExceeded, got \(mapped)")
      return
    }
    #expect((mapped as? LanguageModelError)?.openRouterStatusCode == 400)
  }

  @Test func passesThroughOpenRouterErrors() {
    let original = OpenRouterError.unsupportedCapability("no vision")
    let mapped = ErrorMapper.map(original)
    #expect(mapped as? OpenRouterError == original)
  }

  @Test func mapsHTTPAndCancel() {
    let http = ErrorMapper.map(APIError(kind: .api, message: "boom", statusCode: 500))
    #expect(http as? OpenRouterError == .http(status: 500, message: "boom"))

    let cancel = ErrorMapper.map(URLError(.cancelled))
    #expect(cancel is CancellationError)

    let notFound = ErrorMapper.map(APIError(kind: .notFound, message: "gone", statusCode: 404))
    #expect(notFound as? OpenRouterError == .notFound(message: "gone"))
  }

  @Test func mapsEmptyStreamMessages() {
    let empty = ErrorMapper.map(
      APIError(kind: .api, message: "Stream ended without any decodable chat chunks.")
    )
    #expect(empty as? OpenRouterError == .emptyStream)

    let malformed = ErrorMapper.map(
      APIError(kind: .invalidRequest, message: "Too many consecutive malformed SSE frames.")
    )
    #expect(malformed as? OpenRouterError == .emptyStream)
  }
}
