import Foundation
import Testing

@testable import OpenRouterAPI

@Suite struct APIErrorTests {
  @Test func classifiesHTTPBodies() {
    let auth = APIError(
      statusCode: 401,
      body: Data(#"{"error":{"message":"Invalid API key","code":401}}"#.utf8)
    )
    #expect(auth.kind == .authentication)

    let rate = APIError(
      statusCode: 429,
      body: Data(#"{"error":{"message":"Rate limit exceeded"}}"#.utf8)
    )
    #expect(rate.kind == .rateLimit)

    let credits = APIError(
      statusCode: 402,
      body: Data(#"{"error":{"message":"Insufficient credits"}}"#.utf8)
    )
    #expect(credits.kind == .insufficientCredits)

    let context = APIError(
      statusCode: 400,
      body: Data(#"{"error":{"message":"This model's maximum context length was exceeded"}}"#.utf8)
    )
    #expect(context.kind == .contextLength)
  }

  @Test func localizedDescriptionIncludesStatus() {
    let err = APIError(kind: .api, message: "boom", statusCode: 500)
    #expect(err.errorDescription?.contains("boom") == true)
    #expect(err.errorDescription?.contains("500") == true)
  }

  @Test func parsesSymbolicEnvelopeCodeWithoutUsingRawJSON() {
    let err = APIError(
      statusCode: 500,
      body: Data(
        #"{"error":{"message":"Provider disconnected unexpectedly","code":"server_error"}}"#.utf8
      )
    )
    #expect(err.message == "Provider disconnected unexpectedly")
    #expect(err.code == "server_error")
    #expect(err.kind == .api)
    #expect(err.message.contains("{\"error\"") == false)
  }

  @Test func classifiesSymbolicAndNumericStreamCodesWithoutHTTPStatus() {
    let rate = APIError(message: "slow down", code: "rate_limit_exceeded")
    #expect(rate.kind == .rateLimit)
    #expect(rate.statusCode == nil)

    let auth = APIError(message: "bad key", code: "401")
    #expect(auth.kind == .authentication)
    #expect(auth.statusCode == nil)

    let context = APIError(message: "too long", code: "context_length_exceeded")
    #expect(context.kind == .contextLength)
    #expect(context.statusCode == nil)
  }
}
