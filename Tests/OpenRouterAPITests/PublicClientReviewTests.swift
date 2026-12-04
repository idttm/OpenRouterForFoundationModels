import Foundation
import Synchronization
import Testing

@testable import OpenRouterAPI

/// A clock a test moves by hand.
final class ManualClock: Sendable {
  private let current: Mutex<Date>
  init(_ start: Date) { current = Mutex(start) }
  var now: Date { current.withLock { $0 } }
  func advance(_ seconds: TimeInterval) { current.withLock { $0 += seconds } }
}

/// Answers every request after a delay, with a fixed body.
struct SlowTransport: OpenRouterHTTPTransport {
  enum Wait: Sendable {
    /// Moves a manual clock forward, then answers at once.
    case clock(ManualClock, seconds: TimeInterval)
    /// Sleeps in real time; cancellation ends the sleep.
    case cooperative(seconds: TimeInterval)
    /// Sleeps in real time and ignores cancellation.
    case stubborn(seconds: TimeInterval)
  }

  let wait: Wait
  let body: String

  func data(for request: URLRequest) async throws -> (Data, URLResponse) {
    switch wait {
    case .clock(let clock, let seconds):
      clock.advance(seconds)
    case .cooperative(let seconds):
      try await Task.sleep(for: .seconds(seconds))
    case .stubborn(let seconds):
      // A detached task's value is not cancelled with its waiter.
      await Task.detached { try? await Task.sleep(for: .seconds(seconds)) }.value
    }
    let response = HTTPURLResponse(
      url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!
    return (Data(body.utf8), response)
  }

  func bytes(
    for request: URLRequest
  ) async throws -> (AsyncThrowingStream<UInt8, Error>, URLResponse) {
    throw URLError(.unsupportedURL)
  }
}

/// 0.4.0 review: tool-call arguments, the model list, the deadline, a rate
/// limit inside a 200, schema order after a round trip, `none` spellings and
/// the context-window parser.
@Suite struct PublicClientReviewTests {
  static func client(
    _ transport: any OpenRouterHTTPTransport,
    retry: OpenRouterRetryPolicy = .disabled
  ) -> OpenRouterClient {
    OpenRouterClient(
      configuration: .init(
        auth: .apiKey("sk-or-fixture"), baseURL: URL(string: "https://openrouter.ai/api/v1")!,
        retryPolicy: retry),
      transport: transport
    )
  }

  // MARK: - 1. A call without an argument list

  @Test("A call whose arguments are absent or null is unfinished; an empty string is {}")
  func missingArgumentsAreUnfinished() throws {
    let body = #"""
      {"choices":[{"finish_reason":"tool_calls","message":{"tool_calls":[
        {"id":"call_1","type":"function","function":{"name":"one","arguments":"{\"q\":\"x\"}"}},
        {"id":"call_2","type":"function","function":{"name":"two"}},
        {"id":"call_3","type":"function","function":{"name":"three","arguments":null}},
        {"id":"call_4","type":"function","function":{"name":"four","arguments":"  \n"}}
      ]}}]}
      """#
    let response = try OpenRouterClient.decodeResponse(Data(body.utf8), statusCode: 200)
    #expect(
      response.functionCalls == [
        .init(id: "call_1", name: "one", arguments: #"{"q":"x"}"#),
        .init(id: "call_4", name: "four", arguments: "{}"),
      ])
    #expect(
      response.unfinishedFunctionCalls == [
        .init(id: "call_2", name: "two", arguments: ""),
        .init(id: "call_3", name: "three", arguments: ""),
      ])
    #expect(response.assistantMessage?.toolCalls?.map(\.id) == ["call_1", "call_4"])
  }

  // MARK: - 2. One bad row in the model list

  @Test("A model row without an id is skipped; an odd optional field is nil for its row")
  func modelListSkipsBadRows() async throws {
    let body = #"""
      {"data":[
        {"id":"vendor/one","context_length":1000,"top_provider":{"max_completion_tokens":100}},
        {"name":"No id","context_length":2000},
        {"id":"vendor/odd","context_length":"128000","pricing":{"prompt":"0.5","completion":5},
         "top_provider":{"max_completion_tokens":"many","is_moderated":true}},
        "not an object",
        null,
        {"id":"","context_length":3000},
        {"id":"vendor/two","supported_parameters":["tools",7]}
      ]}
      """#
    let transport = ScriptedReplies([.ok(body)])
    let models = try await Self.client(transport).listModels()

    #expect(models.map(\.id) == ["vendor/one", "vendor/odd", "vendor/two"])
    #expect(models[0].contextLength == 1000)
    #expect(models[0].maxCompletionTokens == 100)
    let odd = models[1]
    #expect(odd.contextLength == nil)
    #expect(odd.raw?.objectValue("context_length") == "128000")
    #expect(odd.pricing?.prompt == "0.5")
    #expect(odd.pricing?.completion == nil)
    #expect(odd.topProvider?.maxCompletionTokens == nil)
    #expect(odd.topProvider?.isModerated == true)
    #expect(models[2].supportedParameters == nil)
  }

  // MARK: - 3. Integer precision in object-valued arguments

  @Test("Object-valued arguments keep every integer exactly; one too long to keep is unfinished")
  func objectArgumentsKeepIntegers() throws {
    let body = #"""
      {"model":"vendor/m","choices":[{"finish_reason":"tool_calls","message":{"content":null,"tool_calls":[
        {"id":"call_1","type":"function","function":{"name":"one","arguments":"{\"a\":1}"}},
        {"id":"call_2","type":"function","function":{"name":"two","arguments":{"z":1,"a":{"y":2,"b":3}}}},
        {"type":"function","function":{"name":"noid","arguments":"{}"}},
        {"id":"call_4","function":{"name":"four","arguments":""}},
        {"id":"call_5","type":"function","function":{"name":"five","arguments":"{\"a\":"}},
        "not an object",
        {"id":"call_6","type":"function","function":{"name":"six","arguments":
          {"id":9007199254740993,"neg":-9007199254740993,"wide":123456789012345678901234567890,
           "list":[18446744073709551615,0.25,true,null],"name":"a/b"}}},
        {"id":"call_7","type":"function","function":{"name":"seven","arguments":
          {"huge":12345678901234567890123456789012345678901234567890}}}
      ]}}]}
      """#
    let response = try OpenRouterClient.decodeResponse(Data(body.utf8), statusCode: 200)
    let exact =
      #"{"id":9007199254740993,"list":[18446744073709551615,0.25,true,null],"name":"a\/b","neg":-9007199254740993,"wide":123456789012345678901234567890}"#
    #expect(
      response.functionCalls == [
        .init(id: "call_1", name: "one", arguments: #"{"a":1}"#),
        .init(id: "call_2", name: "two", arguments: #"{"a":{"b":3,"y":2},"z":1}"#),
        .init(id: "call_4", name: "four", arguments: "{}"),
        .init(id: "call_6", name: "six", arguments: exact),
      ])
    #expect(response.unfinishedFunctionCalls.map(\.id) == ["call_5", "call_7"])
    #expect(response.firstChoice?.message?.toolCalls?.first { $0.id == "call_6" }?.arguments == exact)
    // The JSON text parses back to the same integers.
    let parsed = try JSONSerialization.jsonObject(with: Data(exact.utf8)) as? [String: Any]
    #expect((parsed?["id"] as? NSNumber)?.int64Value == 9_007_199_254_740_993)
    #expect((parsed?["neg"] as? NSNumber)?.int64Value == -9_007_199_254_740_993)
  }

  // MARK: - 4. The deadline bounds an attempt

  @Test("A reply that arrives after the deadline is refused with a timeout")
  func lateReplyIsRefused() async throws {
    let start = Date(timeIntervalSince1970: 1_000)
    let clock = ManualClock(start)
    var policy = OpenRouterRetryPolicy(maxRetries: 2, jitter: 0)
    policy.environment = RetryEnvironment(sleep: { _ in }, random: { 0 }, now: { clock.now })
    let transport = SlowTransport(
      wait: .clock(clock, seconds: 10), body: PublicClientTests.successBody)

    do {
      _ = try await Self.client(transport, retry: policy)
        .send(PublicClientTests.request, deadline: start.addingTimeInterval(5))
      Issue.record("expected a timeout")
    } catch {
      #expect((error as? URLError)?.code == .timedOut)
      #expect(OpenRouterClient.attempts(of: error) == 1)
    }
  }

  @Test("An attempt in flight at the deadline is cancelled; the call does not wait for it")
  func inFlightAttemptIsCancelledAtTheDeadline() async throws {
    for wait in [SlowTransport.Wait.cooperative(seconds: 30), .stubborn(seconds: 5)] {
      let transport = SlowTransport(wait: wait, body: PublicClientTests.successBody)
      let started = Date()
      do {
        _ = try await Self.client(transport)
          .send(PublicClientTests.request, deadline: started.addingTimeInterval(0.3))
        Issue.record("expected a timeout")
      } catch {
        #expect((error as? URLError)?.code == .timedOut)
      }
      #expect(Date().timeIntervalSince(started) < 3)
    }
  }

  // MARK: - 5. A rate limit inside a 200

  @Test("A 429 error object in a 200 body keeps the response's Retry-After")
  func embeddedRateLimitKeepsItsWait() async throws {
    let limited = #"{"error":{"code":429,"message":"Rate limit exceeded"}}"#
    do {
      _ = try OpenRouterClient.decodeResponse(
        Data(limited.utf8), statusCode: 200, headers: ["Retry-After": "4"])
      Issue.record("expected an error")
    } catch let error as OpenRouterAPIError {
      #expect(error.retryAfterSeconds == 4)
    }

    let log = SleepLog()
    let transport = ScriptedReplies([
      .http(status: 200, headers: ["Retry-After": "4"], body: limited),
      .ok(PublicClientTests.successBody),
    ])
    let reply = try await Self.client(transport, retry: PublicClientTests.retrying(log))
      .send(PublicClientTests.request)
    #expect(reply.text == "Hi")
    #expect(await log.waits == [4])
    #expect(await transport.requests.count == 2)
  }

  // MARK: - 6. Schema order after a round trip

  @Test("A request with ordered schemas encodes to the same bytes after a decode")
  func orderedSchemaSurvivesRoundTrip() throws {
    let schema: JSONValue = [
      "type": "object",
      "properties": [
        "z": ["type": "string"],
        "a": [
          "type": "object",
          "properties": ["y": ["type": "integer"], "b": ["type": "boolean"]],
          "x-order": ["y", "b"],
        ],
      ],
      "x-order": ["z", "a"],
    ]
    let request = OpenRouterChatRequest(
      model: "vendor/m", messages: [.user("Hi")], stream: false,
      tools: [.function(.init(name: "lookup", description: "Look up", parameters: schema))],
      responseFormat: .jsonSchema(name: "answer", strict: true, schema: schema))
    let first = try request.encodedBody()
    let text = String(decoding: first, as: UTF8.self)
    #expect(text.contains(#""properties":{"z":{"type":"string"},"a":{"properties":{"y":"#))

    let decoded = try OpenRouterChatRequest(encodedBody: first)
    let second = try decoded.encodedBody()
    #expect(String(decoding: second, as: UTF8.self) == text)
    // And once more: the decoded value is stable.
    #expect(try OpenRouterChatRequest(encodedBody: second).encodedBody() == first)
  }

  // MARK: - 7. `none` spellings

  @Test("toolChoice .disabled writes \"none\"; a decoded \"none\" is .disabled; effort likewise")
  func disabledToolChoice() throws {
    let request = OpenRouterChatRequest(
      model: "vendor/m", messages: [.user("Hi")], stream: false,
      tools: [.webSearch(.init())], toolChoice: .disabled,
      reasoning: .init(effort: .disabled))
    let text = String(decoding: try request.encodedBody(), as: UTF8.self)
    #expect(text.contains(#""tool_choice":"none""#))
    #expect(text.contains(#""effort":"none""#))

    let choice = try JSONDecoder().decode(OpenRouterToolChoice.self, from: Data(#""none""#.utf8))
    #expect(choice == .disabled)
    let effort = try JSONDecoder().decode(
      OpenRouterReasoningConfig.Effort.self, from: Data(#""none""#.utf8))
    #expect(effort == .disabled)
    #expect(try OpenRouterChatRequest(encodedBody: Data(text.utf8)).toolChoice == .disabled)
  }

  // MARK: - 9. The context-window parser

  @Test("Context numbers are read whole, with grouping separators; an unknown form is nil")
  func contextNumbersReadWhole() {
    func window(_ number: String) -> Int? {
      OpenRouterAPIError(
        kind: .contextLength,
        message: "This endpoint's maximum context length is \(number) tokens."
      ).contextWindow
    }
    #expect(window("128000") == 128_000)
    #expect(window("128,000") == 128_000)
    #expect(window("128 000") == 128_000)
    #expect(window("128_000") == 128_000)
    #expect(window("128\u{202F}000") == 128_000)
    #expect(window("1,048,576") == 1_048_576)
    #expect(window("128.000") == nil)
    #expect(window("1,28,000") == nil)
    #expect(window("128,000 000") == nil)
    #expect(window("128,0000") == nil)

    let error = OpenRouterAPIError(
      kind: .contextLength,
      message: "maximum context length is 131,072 tokens. However, you requested about 140,500 tokens.")
    #expect(error.contextWindow == 131_072)
    #expect(error.contextTokenCount == 140_500)
  }
}
