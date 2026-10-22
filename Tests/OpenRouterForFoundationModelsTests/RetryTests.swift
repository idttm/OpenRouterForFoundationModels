import Foundation
import FoundationModels
import Testing

@testable import OpenRouterAPI
@_spi(Testing) @testable import OpenRouterForFoundationModels

/// Retries before the first byte, through a real `LanguageModelSession`.
@Suite struct RetryTests {
  // MARK: - Fixtures

  /// Records the waits a retry loop asks for instead of sleeping.
  actor SleepRecorder {
    private(set) var delays: [TimeInterval] = []
    func record(_ delay: TimeInterval) { delays.append(delay) }
  }

  /// A transport whose attempts can fail before or after the first byte.
  actor FlakyTransport: OpenRouterHTTPTransport {
    enum Step: Sendable {
      case reply(ScriptedOpenRouterTransport.Reply)
      /// The connection fails before any response.
      case fail(URLError)
      /// A 200 stream that sends `prefix`, then breaks.
      case drop(after: String, error: URLError)
    }

    private var steps: [Step]
    private(set) var requestCount = 0
    var remaining: Int { steps.count }

    init(_ steps: [Step]) {
      self.steps = steps
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
      throw URLError(.unsupportedURL)
    }

    func bytes(
      for request: URLRequest
    ) async throws -> (AsyncThrowingStream<UInt8, Error>, URLResponse) {
      requestCount += 1
      guard !steps.isEmpty else { throw URLError(.resourceUnavailable) }
      let url = request.url ?? URL(string: "https://openrouter.ai/api/v1")!
      switch steps.removeFirst() {
      case .fail(let error):
        throw error
      case .reply(let reply):
        let body = reply.body
        let response = HTTPURLResponse(
          url: url, statusCode: reply.statusCode, httpVersion: "HTTP/1.1", headerFields: reply.headers
        )!
        let stream = AsyncThrowingStream<UInt8, Error> { continuation in
          for byte in body { continuation.yield(byte) }
          continuation.finish()
        }
        return (stream, response)
      case .drop(let prefix, let error):
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!
        let stream = AsyncThrowingStream<UInt8, Error> { continuation in
          for byte in Data(prefix.utf8) { continuation.yield(byte) }
          continuation.finish(throwing: error)
        }
        return (stream, response)
      }
    }
  }

  /// `base` with its sleeps recorded and no jitter.
  private func recording(
    _ base: OpenRouterRetryPolicy = .default,
    into sleeps: SleepRecorder
  ) -> OpenRouterRetryPolicy {
    var policy = base
    policy.environment = RetryEnvironment(sleep: { await sleeps.record($0) }, random: { 0 })
    return policy
  }

  private func makeSession(
    _ transport: any OpenRouterHTTPTransport,
    retry: OpenRouterRetryPolicy
  ) -> LanguageModelSession {
    LanguageModelSession(
      model: SessionFixture.model(
        id: "fixture/retry",
        transport: transport,
        options: OpenRouterRequestOptions(retry: retry)
      )
    )
  }

  private func failure(of session: LanguageModelSession) async -> (any Error)? {
    do {
      _ = try await session.respond(to: "Fail.")
      return nil
    } catch {
      return error
    }
  }

  private static let rateLimited = #"{"error":{"code":429,"message":"Rate limited upstream"}}"#
  private static let unavailable = #"{"error":{"code":503,"message":"No provider available"}}"#

  private func lastResponse(in transcript: Transcript) -> Transcript.Response? {
    transcript.compactMap { entry -> Transcript.Response? in
      if case .response(let response) = entry { return response }
      return nil
    }.last
  }

  // MARK: - Retried

  @Test func rateLimitThenSuccessWaitsTheRetryAfterAndReportsTwoAttempts() async throws {
    let sleeps = SleepRecorder()
    let transport = ScriptedOpenRouterTransport(replies: [
      .error(status: 429, body: Self.rateLimited, headers: ["Retry-After": "2"]),
      SessionFixture.textReply(["after the wait"]),
    ])
    let session = makeSession(transport, retry: recording(into: sleeps))

    let response = try await session.respond(to: "Hello.")

    #expect(response.content == "after the wait")
    #expect((await sleeps.delays) == [2])
    let bodies = await transport.requestBodies
    #expect(bodies.count == 2)
    #expect(bodies.first == bodies.last, "the retry sent a different request")
    #expect(OpenRouterUsageMetadata.attempts(from: response.usage) == 2)
    #expect(lastResponse(in: session.transcript)?.metadata[OpenRouterUsageMetadata.attempts]?.kind == .number(2))
  }

  @Test func serviceUnavailableTwiceThenSuccessBacksOffExponentially() async throws {
    let sleeps = SleepRecorder()
    let transport = ScriptedOpenRouterTransport(replies: [
      .error(status: 503, body: Self.unavailable),
      .error(status: 503, body: Self.unavailable),
      SessionFixture.textReply(["third time"]),
    ])
    let policy = recording(OpenRouterRetryPolicy(initialBackoff: 0.25), into: sleeps)

    let response = try await makeSession(transport, retry: policy).respond(to: "Hello.")

    #expect(response.content == "third time")
    #expect((await sleeps.delays) == [0.25, 0.5])
    #expect((await transport.requests).count == 3)
    #expect(OpenRouterUsageMetadata.attempts(from: response.usage) == 3)
  }

  @Test func rateLimitResetHeaderIsWaitedOut() async throws {
    let sleeps = SleepRecorder()
    let resetMilliseconds = Int((Date().timeIntervalSince1970 + 3) * 1000)
    let transport = ScriptedOpenRouterTransport(replies: [
      .error(status: 429, body: Self.rateLimited, headers: ["X-RateLimit-Reset": String(resetMilliseconds)]),
      SessionFixture.textReply(["reset passed"]),
    ])

    let response = try await makeSession(transport, retry: recording(into: sleeps)).respond(to: "Hello.")

    #expect(response.content == "reset passed")
    let delays = await sleeps.delays
    #expect(delays.count == 1)
    #expect((1.5...3.01).contains(delays.first ?? -1), "waited \(delays) for a reset 3 s away")
  }

  @Test func connectionLostBeforeTheFirstByteIsRetried() async throws {
    let sleeps = SleepRecorder()
    let transport = FlakyTransport([
      .fail(URLError(.networkConnectionLost)),
      .reply(SessionFixture.textReply(["reconnected"])),
    ])

    let response = try await makeSession(transport, retry: recording(into: sleeps)).respond(to: "Hello.")

    #expect(response.content == "reconnected")
    #expect((await transport.requestCount) == 2)
    #expect((await sleeps.delays) == [0.5])
  }

  @Test func inStreamErrorBeforeAnyContentIsRetried() async throws {
    let sleeps = SleepRecorder()
    let transport = ScriptedOpenRouterTransport(replies: [
      .sse([#"{"error":{"code":502,"message":"Provider returned error"},"choices":[]}"#]),
      SessionFixture.textReply(["second provider"]),
    ])

    let response = try await makeSession(transport, retry: recording(into: sleeps)).respond(to: "Hello.")

    #expect(response.content == "second provider")
    #expect((await transport.requests).count == 2)
  }

  // MARK: - Not retried

  @Test func midStreamDropIsNotRetried() async throws {
    let sleeps = SleepRecorder()
    let transport = FlakyTransport([
      .drop(
        after: "data: {\"choices\":[{\"delta\":{\"content\":\"Hel\"}}]}\n\n",
        error: URLError(.networkConnectionLost)
      ),
      .reply(SessionFixture.textReply(["would duplicate"])),
    ])

    let error = await failure(of: makeSession(transport, retry: recording(into: sleeps)))

    #expect(error != nil, "a dropped stream was reported as success")
    #expect((await transport.requestCount) == 1)
    #expect((await transport.remaining) == 1)
    #expect((await sleeps.delays).isEmpty)
  }

  @Test func inStreamErrorAfterContentIsNotRetried() async throws {
    let sleeps = SleepRecorder()
    let transport = ScriptedOpenRouterTransport(replies: [
      .sse([
        #"{"choices":[{"delta":{"content":"partial"}}]}"#,
        #"{"error":{"code":502,"message":"Provider returned error"},"choices":[]}"#,
      ]),
      SessionFixture.textReply(["would duplicate"]),
    ])

    let error = await failure(of: makeSession(transport, retry: recording(into: sleeps)))

    #expect(error != nil)
    #expect((await transport.requests).count == 1)
    #expect((await transport.remainingReplyCount) == 1)
  }

  @Test(arguments: [400, 401, 402, 403, 404, 500])
  func clientErrorsAndInternalErrorsAreNotRetried(status: Int) async throws {
    let sleeps = SleepRecorder()
    let transport = ScriptedOpenRouterTransport(replies: [
      .error(status: status, body: #"{"error":{"code":\#(status),"message":"Fixture failure"}}"#),
      SessionFixture.textReply(["should not be fetched"]),
    ])

    let error = await failure(of: makeSession(transport, retry: recording(into: sleeps)))

    #expect(error != nil)
    #expect((await transport.requests).count == 1, "HTTP \(status) was retried")
    #expect((await sleeps.delays).isEmpty)
  }

  @Test func rateLimitBeyondTheCapFailsWithItsResetDate() async throws {
    let sleeps = SleepRecorder()
    let before = Date()
    let transport = ScriptedOpenRouterTransport(replies: [
      .error(status: 429, body: Self.rateLimited, headers: ["Retry-After": "120"]),
      SessionFixture.textReply(["should not be fetched"]),
    ])

    let error = await failure(of: makeSession(transport, retry: recording(into: sleeps)))

    guard case .rateLimited(let detail)? = error as? LanguageModelError else {
      Issue.record("expected rateLimited, got \(String(describing: error))")
      return
    }
    let reset = try #require(detail.resetDate)
    #expect(reset.timeIntervalSince(before) >= 119 && reset.timeIntervalSince(before) <= 121 + Date().timeIntervalSince(before))
    #expect(detail.metadata[OpenRouterErrorMetadata.attempts] == nil)
    #expect((await sleeps.delays).isEmpty)
    #expect((await transport.requests).count == 1)
  }

  @Test func totalWaitCapEndsRetriesEarly() async throws {
    let sleeps = SleepRecorder()
    let transport = ScriptedOpenRouterTransport(replies: [
      .error(status: 503, body: Self.unavailable),
      .error(status: 503, body: Self.unavailable),
      .error(status: 503, body: Self.unavailable),
      SessionFixture.textReply(["never reached"]),
    ])
    // 1 s, then 2 s would pass the 2.5 s budget.
    let policy = recording(
      OpenRouterRetryPolicy(maxRetries: 5, initialBackoff: 1, maxBackoff: 8, maxTotalWait: 2.5),
      into: sleeps
    )

    let error = await failure(of: makeSession(transport, retry: policy))

    #expect(error as? OpenRouterError == .http(status: 503, message: "No provider available"))
    #expect((await sleeps.delays) == [1])
    #expect((await transport.requests).count == 2)
  }

  @Test func exhaustedRetriesReportTheirAttemptsOnTheError() async throws {
    let sleeps = SleepRecorder()
    let transport = ScriptedOpenRouterTransport(replies: [
      .error(status: 429, body: Self.rateLimited, headers: ["Retry-After": "0"]),
      .error(status: 429, body: Self.rateLimited, headers: ["Retry-After": "0"]),
      .error(status: 429, body: Self.rateLimited, headers: ["Retry-After": "0"]),
      SessionFixture.textReply(["never reached"]),
    ])

    let error = await failure(of: makeSession(transport, retry: recording(into: sleeps)))

    guard case .rateLimited(let detail)? = error as? LanguageModelError else {
      Issue.record("expected rateLimited, got \(String(describing: error))")
      return
    }
    #expect(detail.metadata[OpenRouterErrorMetadata.attempts] as? Int == 3)
    #expect((await sleeps.delays) == [0, 0])
    #expect((await transport.requests).count == 3)
  }

  @Test func disabledPolicyFailsOnTheFirstAttempt() async throws {
    let transport = ScriptedOpenRouterTransport(replies: [
      .error(status: 503, body: Self.unavailable),
      SessionFixture.textReply(["never reached"]),
    ])

    let error = await failure(of: makeSession(transport, retry: .disabled))

    #expect(error as? OpenRouterError == .http(status: 503, message: "No provider available"))
    #expect((await transport.requests).count == 1)
  }

  // MARK: - Cancellation

  @Test func cancellationDuringBackoffEndsWithoutAnotherRequest() async throws {
    let (started, signal) = AsyncStream<TimeInterval>.makeStream()
    var policy = OpenRouterRetryPolicy(initialBackoff: 30, maxBackoff: 30, maxTotalWait: 60)
    policy.environment = RetryEnvironment(
      sleep: { delay in
        signal.yield(delay)
        try await Task.sleep(for: .seconds(delay))
      },
      random: { 0 }
    )
    let transport = ScriptedOpenRouterTransport(replies: [
      .error(status: 503, body: Self.unavailable),
      SessionFixture.textReply(["never reached"]),
    ])
    let session = makeSession(transport, retry: policy)
    let clock = ContinuousClock()
    let start = clock.now

    let task = Task { try await session.respond(to: "Wait for me.").content }
    var waits = started.makeAsyncIterator()
    let delay = await waits.next()
    #expect(delay == 30)
    task.cancel()
    let result = await task.result

    #expect(clock.now - start < .seconds(20), "the backoff was not cancelled")
    switch result {
    case .success:
      Issue.record("a cancelled request succeeded")
    case .failure(let error):
      #expect(error is CancellationError, "cancellation surfaced as \(error)")
    }
    #expect((await transport.requests).count == 1)
    #expect((await transport.remainingReplyCount) == 1)
  }

  // MARK: - Policy arithmetic

  @Test func delaysFollowTheBackoffJitterAndBudget() throws {
    let policy = OpenRouterRetryPolicy.default
    let now = Date()
    let unavailable = APIError(kind: .api, message: "down", statusCode: 503)

    #expect(policy.delay(beforeRetry: 1, after: unavailable, waited: 0, now: now, random: 0) == 0.5)
    #expect(policy.delay(beforeRetry: 2, after: unavailable, waited: 0.5, now: now, random: 0) == 1)
    // Jitter shortens a computed wait by at most `jitter`.
    let shortest = try #require(policy.delay(beforeRetry: 1, after: unavailable, waited: 0, now: now, random: 0.999))
    #expect(shortest >= 0.4 && shortest < 0.5)
    // Past the retry count or the wait budget: no retry.
    #expect(policy.delay(beforeRetry: 3, after: unavailable, waited: 0, now: now, random: 0) == nil)
    #expect(policy.delay(beforeRetry: 1, after: unavailable, waited: 11.8, now: now, random: 0) == nil)

    var limited = APIError(kind: .rateLimit, message: "slow", statusCode: 429)
    limited.retryAfterSeconds = 3
    #expect(policy.delay(beforeRetry: 1, after: limited, waited: 0, now: now, random: 0.999) == 3)
    limited.retryAfterSeconds = nil
    limited.resetDate = now.addingTimeInterval(4)
    #expect(policy.delay(beforeRetry: 1, after: limited, waited: 0, now: now, random: 0) == 4)

    let notRetried: [any Error] = [
      APIError(kind: .invalidRequest, message: "bad", statusCode: 400),
      APIError(kind: .api, message: "bug", statusCode: 500),
      CancellationError(),
      URLError(.cancelled),
      URLError(.notConnectedToInternet),
      OpenRouterError.missingOrInvalidCredential,
    ]
    for error in notRetried {
      #expect(policy.delay(beforeRetry: 1, after: error, waited: 0, now: now, random: 0) == nil, "\(error)")
    }
    #expect(policy.delay(beforeRetry: 1, after: URLError(.networkConnectionLost), waited: 0, now: now, random: 0) == 0.5)
    // A symbolic rate-limit code inside an HTTP 200 stream.
    let inStream = APIError(message: "busy", code: "rate_limited")
    #expect(policy.delay(beforeRetry: 1, after: inStream, waited: 0, now: now, random: 0) == 0.5)
  }

  @Test func retriesAreOnByDefaultAndKeyTheExecutor() {
    let plain = OpenRouterLanguageModel(name: "org/m", auth: .apiKey("k"))
    #expect(plain.requestOptions.retry == .default)
    #expect(OpenRouterRetryPolicy.default.maxRetries == 2)
    #expect(OpenRouterRetryPolicy.disabled.maxRetries == 0)

    let off = OpenRouterLanguageModel(
      name: "org/m",
      auth: .apiKey("k"),
      requestOptions: OpenRouterRequestOptions(retry: .disabled)
    )
    #expect(off.executorConfiguration.requestOptions.retry == .disabled)
    #expect(plain.executorConfiguration != off.executorConfiguration)
  }
}
