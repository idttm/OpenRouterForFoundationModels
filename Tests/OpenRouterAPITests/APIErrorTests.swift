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

    let timeout = APIError(message: "provider timed out", code: "408")
    #expect(timeout.kind == .timeout)
    #expect(timeout.statusCode == nil)
  }

  @Test func classifiesRequestTimeoutStatus() {
    let timeout = APIError(statusCode: 408, body: Data(#"{"error":{"message":"Request timeout"}}"#.utf8))
    #expect(timeout.kind == .timeout)
  }

  // MARK: - Retry-After

  private func response(_ headers: [String: String], status: Int = 429) -> HTTPURLResponse {
    HTTPURLResponse(
      url: URL(string: "https://openrouter.ai/api/v1/chat/completions")!,
      statusCode: status,
      httpVersion: "HTTP/1.1",
      headerFields: headers
    )!
  }

  @Test func retryAfterSecondsBecomeAResetDate() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var error = APIError(kind: .rateLimit, message: "slow", statusCode: 429)
    error.applyRetryHeaders(from: response(["Retry-After": "45"]), now: now)
    #expect(error.retryAfterSeconds == 45)
    #expect(error.resetDate == now.addingTimeInterval(45))
  }

  @Test func retryAfterHTTPDateIsReadAsGMT() {
    var error = APIError(kind: .rateLimit, message: "slow", statusCode: 429)
    error.applyRetryHeaders(from: response(["Retry-After": "Wed, 21 Oct 2015 07:28:00 GMT"]))
    #expect(error.retryAfterSeconds == nil)
    #expect(error.resetDate == Date(timeIntervalSince1970: 1_445_412_480))
  }

  @Test func rateLimitResetHeaderInMillisecondsIsTheFallback() {
    var error = APIError(kind: .rateLimit, message: "slow", statusCode: 429)
    error.applyRetryHeaders(from: response(["X-RateLimit-Reset": "1800000000000"]))
    #expect(error.resetDate == Date(timeIntervalSince1970: 1_800_000_000))

    var seconds = APIError(kind: .rateLimit, message: "slow", statusCode: 429)
    seconds.applyRetryHeaders(from: response(["X-RateLimit-Reset": "1800000000"]))
    #expect(seconds.resetDate == Date(timeIntervalSince1970: 1_800_000_000))
  }

  @Test func clientCheckAttachesTheResetDateToHTTPErrors() {
    let reply = response(["Retry-After": "5"])
    let before = Date()
    do {
      try OpenRouterClient.check(reply, body: Data(#"{"error":{"message":"Rate limited"}}"#.utf8))
      Issue.record("expected a thrown APIError")
    } catch let error as APIError {
      #expect(error.kind == .rateLimit)
      #expect(error.retryAfterSeconds == 5)
      let wait = error.resetDate.map { $0.timeIntervalSince(before) } ?? -1
      #expect(wait >= 5 && wait < 60)
    } catch {
      Issue.record("unexpected error \(error)")
    }
  }
}
