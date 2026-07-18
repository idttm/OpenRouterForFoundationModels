import Foundation
import FoundationModels
import Testing

@testable import OpenRouterAPI
@testable import OpenRouterForFoundationModels

@Suite struct ErrorMapperTests {
  @Test func mapsRateLimitAndAuth() {
    let rate = ErrorMapper.map(APIError(kind: .rateLimit, message: "slow down", statusCode: 429))
    #expect(rate is LanguageModelError)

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
    #expect(mapped is LanguageModelError)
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
