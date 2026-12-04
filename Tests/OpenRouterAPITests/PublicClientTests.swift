import Foundation
import Testing

@testable import OpenRouterAPI

/// A scripted transport: replies are served in order, every request recorded.
actor ScriptedReplies: OpenRouterHTTPTransport {
  enum Reply: Sendable {
    case http(status: Int, headers: [String: String], body: String)
    case failure(URLError.Code)

    static func ok(_ body: String) -> Reply { .http(status: 200, headers: [:], body: body) }
  }

  private var pending: [Reply]
  private(set) var requests: [URLRequest] = []

  init(_ replies: [Reply]) {
    pending = replies
  }

  func data(for request: URLRequest) async throws -> (Data, URLResponse) {
    requests.append(request)
    guard !pending.isEmpty else { throw URLError(.resourceUnavailable) }
    switch pending.removeFirst() {
    case .failure(let code):
      throw URLError(code)
    case .http(let status, let headers, let body):
      let response = HTTPURLResponse(
        url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
      return (Data(body.utf8), response)
    }
  }

  func bytes(
    for request: URLRequest
  ) async throws -> (AsyncThrowingStream<UInt8, Error>, URLResponse) {
    let (data, response) = try await self.data(for: request)
    return (
      AsyncThrowingStream { continuation in
        for byte in data { continuation.yield(byte) }
        continuation.finish()
      }, response
    )
  }
}

/// Records the waits a retry loop asks for, without waiting.
actor SleepLog {
  private(set) var waits: [TimeInterval] = []
  func record(_ seconds: TimeInterval) { waits.append(seconds) }
}

@Suite struct PublicClientTests {
  static let request = OpenRouterChatRequest(
    model: "vendor/model-a", messages: [.user("Hello")], stream: false)

  static let successBody = #"""
    {"id":"gen-1","model":"vendor/model-a","choices":[{"index":0,"finish_reason":"stop",
    "message":{"role":"assistant","content":"Hi"}}],
    "usage":{"prompt_tokens":3,"completion_tokens":1,"total_tokens":4}}
    """#

  static func client(
    _ transport: ScriptedReplies,
    auth: AuthMode = .apiKey("sk-or-fixture"),
    baseURL: String = "https://openrouter.ai/api/v1",
    retry: OpenRouterRetryPolicy = .disabled
  ) -> OpenRouterClient {
    OpenRouterClient(
      configuration: .init(auth: auth, baseURL: URL(string: baseURL)!, retryPolicy: retry),
      transport: transport
    )
  }

  static func json(_ data: Data?) throws -> JSONValue {
    try JSONDecoder().decode(JSONValue.self, from: try #require(data))
  }

  // MARK: - Endpoint rule

  @Test("An API key bound for a custom HTTPS host is refused on every path before the transport")
  func keyToCustomHostIsRefused() async throws {
    let transport = ScriptedReplies([.ok(Self.successBody)])
    let client = Self.client(transport, baseURL: "https://relay.example/v1")

    await #expect(throws: OpenRouterEndpointError.self) { _ = try await client.send(Self.request) }
    await #expect(throws: OpenRouterEndpointError.self) {
      _ = try await client.sendWithHTTPDetails(Self.request)
    }
    await #expect(throws: OpenRouterEndpointError.self) { _ = try await client.listModels() }
    await #expect(throws: OpenRouterEndpointError.self) {
      for try await _ in client.stream(Self.request) {}
    }
    #expect(throws: OpenRouterEndpointError.self) { _ = try client.urlRequest(for: Self.request) }
    #expect(await transport.requests.isEmpty)
  }

  @Test("A key over plain HTTP or with user info is refused; a relay may use HTTPS or loopback only")
  func endpointRuleCases() {
    func validate(_ auth: AuthMode, _ url: String) -> Bool {
      (try? OpenRouterClient.Configuration(auth: auth, baseURL: URL(string: url)!).validate())
        != nil
    }
    #expect(validate(.apiKey("k"), "https://openrouter.ai/api/v1"))
    #expect(!validate(.apiKey("k"), "http://openrouter.ai/api/v1"))
    #expect(!validate(.apiKey("k"), "https://user:pw@openrouter.ai/api/v1"))
    #expect(!validate(.apiKey("k"), "https://openrouter.ai.example/api/v1"))
    #expect(validate(.proxied(headers: [:]), "https://relay.example/v1"))
    #expect(validate(.proxied(headers: [:]), "http://127.0.0.1:8080/v1"))
    #expect(validate(.proxied(headers: [:]), "http://localhost/v1"))
    #expect(!validate(.proxied(headers: [:]), "http://relay.example/v1"))
    #expect(!validate(.proxied(headers: [:]), "ftp://relay.example/v1"))
  }

  @Test("The relay mode sends the host's headers, sanitised, and no Authorization of the package's")
  func relaySendsHostHeaders() async throws {
    let transport = ScriptedReplies([.ok(Self.successBody)])
    let client = Self.client(
      transport,
      auth: .proxied(headers: [
        "X-Relay-Session": "session-fixture",
        "Authorization": "Bearer smuggled",
        "Cookie": "c=1",
        "X-Trace": "a\r\nInjected: yes",
      ]),
      baseURL: "https://relay.example/v1"
    )

    _ = try await client.send(Self.request, headers: ["Authorization": "Bearer extra"])

    let sent = try #require(await transport.requests.first)
    #expect(sent.url?.absoluteString == "https://relay.example/v1/chat/completions")
    #expect(sent.value(forHTTPHeaderField: "X-Relay-Session") == "session-fixture")
    #expect(sent.value(forHTTPHeaderField: "Authorization") == nil)
    #expect(sent.value(forHTTPHeaderField: "Cookie") == nil)
    #expect(sent.value(forHTTPHeaderField: "X-Trace") == "aInjected: yes")
    #expect(sent.value(forHTTPHeaderField: "Content-Type") == "application/json")
  }

  @Test("urlRequest(for:) is exactly what send sends")
  func urlRequestEqualsSentRequest() async throws {
    let transport = ScriptedReplies([.ok(Self.successBody)])
    let client = OpenRouterClient(
      configuration: .init(
        auth: .apiKey("sk-or-fixture"),
        appAttribution: AppAttribution(referer: "https://app.example", title: "Example")
      ),
      transport: transport
    )
    var request = Self.request
    request.stream = true  // the client sets it from the path

    _ = try await client.send(request, headers: ["X-Extra": "1"])
    let built = try client.urlRequest(for: request, headers: ["X-Extra": "1"])
    let sent = try #require(await transport.requests.first)

    #expect(sent.url == built.url)
    #expect(sent.httpMethod == "POST")
    #expect(sent.allHTTPHeaderFields == built.allHTTPHeaderFields)
    #expect(sent.httpBody == built.httpBody)
    #expect(sent.value(forHTTPHeaderField: "Authorization") == "Bearer sk-or-fixture")
    #expect(sent.value(forHTTPHeaderField: "HTTP-Referer") == "https://app.example")
    #expect(sent.value(forHTTPHeaderField: "X-OpenRouter-Title") == "Example")
    #expect(try Self.json(sent.httpBody).objectValue("stream") == .bool(false))
    var sentAsIs = request
    sentAsIs.stream = false
    #expect(sent.httpBody == (try sentAsIs.encodedBody()))
  }

  // MARK: - Request wire pieces

  static let richRequest = OpenRouterChatRequest(
    model: "vendor/model-a",
    messages: [
      OpenRouterMessage(role: .system, content: .text("Be brief."), cacheControl: .init()),
      .user([
        .text(text: "What is this?"),
        .imageURL(url: "data:image/png;base64,AAAA", detail: "low"),
      ]),
      OpenRouterMessage(
        role: .assistant,
        content: nil,
        toolCalls: [.init(id: "call_1", function: .init(name: "lookup", arguments: #"{"q":"x"}"#))],
        reasoningDetails: [["type": "reasoning.encrypted", "data": "opaque"]]
      ),
      .tool(id: "call_1", content: "found"),
    ],
    stream: false,
    tools: [
      .function(
        OpenRouterFunctionTool(
          name: "lookup", description: "Look up", parameters: ["type": "object"], strict: true)),
      .function(OpenRouterFunctionTool(name: "plain", description: nil, parameters: [:])),
      .webSearch(
        OpenRouterWebSearchTool(
          engine: "exa", mode: "fast", maxUses: 2, maxTotalResults: 8, maxResults: 4,
          maxCharacters: 500,
          userLocation: .init(city: "Paris", region: "IDF", country: "FR"),
          allowedDomains: ["example.org"], excludedDomains: ["example.net"])),
      .server(type: "openrouter:other_tool", parameters: ["level": 1]),
      .raw(["type": "custom", "anything": [1, 2]]),
    ],
    toolChoice: .function(name: "lookup"),
    parallelToolCalls: false,
    responseFormat: .jsonSchema(name: "Out", strict: true, schema: ["type": "object"]),
    models: ["vendor/model-b"],
    provider: ProviderPreferences(order: ["prov"]),
    plugins: [.web(maxResults: 3)],
    reasoning: OpenRouterReasoningConfig(effort: .low),
    maxCompletionTokens: 256,
    maxToolCalls: 3
  )

  @Test("Each wire piece is written where Chat Completions reads it")
  func encodesWirePieces() throws {
    let body = try Self.json(try Self.richRequest.encodedBody())
    #expect(body.objectValue("max_completion_tokens") == 256)
    #expect(body.objectValue("max_tokens") == nil)
    #expect(body.objectValue("max_tool_calls") == 3)
    #expect(body.objectValue("parallel_tool_calls") == false)
    #expect(body.objectValue("tool_choice") == ["type": "function", "function": ["name": "lookup"]])
    #expect(body.objectValue("models") == ["vendor/model-b"])
    #expect(body.objectValue("reasoning") == ["effort": "low"])
    #expect(body.objectValue("response_format")?.objectString("type") == "json_schema")

    guard case .array(let tools)? = body.objectValue("tools") else {
      Issue.record("no tools")
      return
    }
    #expect(tools[0].objectValue("function")?.objectValue("strict") == true)
    #expect(tools[1].objectValue("function")?.objectValue("strict") == nil)
    #expect(
      tools[2]
        == [
          "type": "openrouter:web_search",
          "parameters": [
            "engine": "exa", "mode": "fast", "max_uses": 2, "max_total_results": 8,
            "max_results": 4, "max_characters": 500,
            "user_location": [
              "type": "approximate", "city": "Paris", "region": "IDF", "country": "FR",
            ],
            "allowed_domains": ["example.org"], "excluded_domains": ["example.net"],
          ],
        ])
    #expect(tools[3] == ["type": "openrouter:other_tool", "parameters": ["level": 1]])
    #expect(tools[4] == ["type": "custom", "anything": [1, 2]])
    #expect(
      JSONValue.encoded(OpenRouterTool.webSearch(OpenRouterWebSearchTool()))
        == ["type": "openrouter:web_search"])

    guard case .array(let messages)? = body.objectValue("messages") else {
      Issue.record("no messages")
      return
    }
    #expect(
      messages[0].objectValue("content")
        == [["type": "text", "text": "Be brief.", "cache_control": ["type": "ephemeral"]]])
    #expect(
      messages[1].objectValue("content")
        == [
          ["type": "text", "text": "What is this?"],
          ["type": "image_url", "image_url": ["url": "data:image/png;base64,AAAA", "detail": "low"]],
        ])
    #expect(messages[2].objectValue("content") == nil)
    #expect(
      messages[2].objectValue("tool_calls")
        == [
          ["id": "call_1", "type": "function", "function": ["name": "lookup", "arguments": #"{"q":"x"}"#]]
        ])
    #expect(messages[2].objectValue("reasoning_details") == [["type": "reasoning.encrypted", "data": "opaque"]])
    #expect(messages[3] == ["role": "tool", "content": "found", "tool_call_id": "call_1"])
  }

  @Test("Encode, decode, encode gives the same bytes; what a typed case cannot hold stays raw")
  func requestRoundTrip() throws {
    var request = Self.richRequest
    request.messages.append(.raw(["role": "assistant", "content": nil, "refusal": "no"]))
    request.messages.append(.user([.raw(["type": "input_audio", "input_audio": ["data": "AA"]])]))

    let first = try request.encodedBody()
    let decoded = try JSONDecoder().decode(OpenRouterChatRequest.self, from: first)
    let second = try decoded.encodedBody()
    #expect(first == second)
    // Sorted keys: the same value always gives the same bytes.
    #expect(try request.encodedBody() == first)

    let tools = try #require(decoded.tools)
    #expect(tools[0].functionTool?.function.strict == true)
    #expect(tools[1].functionTool?.function.strict == nil)
    if case .webSearch(let search) = tools[2] {
      #expect(search.maxUses == 2)
      #expect(search.userLocation?.country == "FR")
    } else {
      Issue.record("web search did not decode typed")
    }
    #expect(tools[3] == .server(type: "openrouter:other_tool", parameters: ["level": 1]))
    #expect(tools[4] == .raw(["type": "custom", "anything": [1, 2]]))
    #expect(decoded.messages[0].cacheControl == OpenRouterCacheControl())
    #expect(decoded.messages[2].toolCalls?.first?.id == "call_1")
    #expect(decoded.messages[4].raw != nil)
    #expect(decoded.messages[4].role == .assistant)
    #expect(
      decoded.messages[5].content
        == .parts([.raw(["type": "input_audio", "input_audio": ["data": "AA"]])]))
    #expect(decoded.maxCompletionTokens == 256)
    #expect(decoded.maxToolCalls == 3)
  }

  @Test("A web search entry with a field this package does not model stays raw")
  func unknownWebSearchFieldIsRaw() throws {
    let json = #"{"type":"openrouter:web_search","parameters":{"max_uses":1,"future_knob":true}}"#
    let tool = try JSONDecoder().decode(OpenRouterTool.self, from: Data(json.utf8))
    guard case .raw = tool else {
      Issue.record("expected raw, got \(tool)")
      return
    }
    #expect(JSONValue.encoded(tool) == JSONValue.parsed(json))
  }

  // MARK: - Response

  static let fullBody = #"""
    {"id":"gen-42","model":"vendor/served-model","object":"chat.completion","provider":"Prov",
     "choices":[{"index":0,"finish_reason":"tool_calls","native_finish_reason":"TOOL_USE",
       "message":{"role":"assistant","content":"Paris é a capital.","refusal":"partly declined",
         "reasoning":"thinking","reasoning_details":[{"type":"reasoning.text","text":"r","signature":"s"}],
         "annotations":[
           {"type":"url_citation","url_citation":{"url":"https://a.example","title":"A","content":"snippet",
             "start_index":0,"end_index":5,"published_date":"2026-01-02"}},
           {"type":"url_citation","url_citation":{"url":"https://a.example","title":"A again","start_index":6,"end_index":7}},
           {"type":"url_citation","url_citation":{"url":"https://b.example","start_index":3,"end_index":999,"publishedDate":"2025"}},
           {"type":"url_citation","url_citation":{"url":"https://c.example","date":20240101}},
           {"type":"file_annotation","file":{"name":"x"}}
         ],
         "tool_calls":[
           {"id":"call_a","type":"function","function":{"name":"lookup","arguments":"{\"q\":\"x\"}"}},
           {"id":"call_s","type":"openrouter:web_search","function":{"name":"search","arguments":"{}"}}
         ]}}],
     "usage":{"input_tokens":120,"output_tokens":30,"total_tokens":150,"cost":0.0123,"is_byok":false,
       "prompt_tokens_details":{"cached_tokens":100,"cache_write_tokens":7},
       "completion_tokens_details":{"reasoning_tokens":11},
       "cost_details":{"upstream_inference_cost":0.01},
       "server_tool_use":{"web_search_requests":2},
       "server_tool_use_details":{"tool_calls_executed":3}}}
    """#

  @Test("A full response decodes: text, refusal, calls, citations, usage with server tools, served model")
  func decodesFullResponse() throws {
    let response = try OpenRouterClient.decodeResponse(Data(Self.fullBody.utf8), statusCode: 200)
    #expect(response.id == "gen-42")
    #expect(response.model == "vendor/served-model")
    #expect(response.text == "Paris é a capital.")
    #expect(response.refusal == "partly declined")
    #expect(response.finishReason == .toolCalls)
    #expect(response.rawFinishReason == "tool_calls")
    #expect(response.nativeFinishReason == "TOOL_USE")
    #expect(response.firstChoice?.message?.reasoning == "thinking")
    #expect(response.reasoningDetails == [["type": "reasoning.text", "text": "r", "signature": "s"]])

    #expect(response.functionCalls == [.init(id: "call_a", name: "lookup", arguments: #"{"q":"x"}"#)])
    #expect(response.unfinishedFunctionCalls.isEmpty)

    let citations = response.citations
    #expect(citations.map(\.url) == ["https://a.example", "https://b.example", "https://c.example"])
    #expect(citations[0].title == "A")
    #expect(citations[0].content == "snippet")
    #expect(citations[0].publishedDate == "2026-01-02")
    #expect(citations[0].range == 0..<5)
    #expect(citations[1].range == nil)
    #expect(citations[1].startIndex == 3)
    #expect(citations[1].endIndex == 999)
    #expect(citations[1].publishedDate == "2025")
    #expect(citations[2].publishedDate == "20240101")
    #expect(response.firstChoice?.message?.annotations?.last?.type == "file_annotation")

    let usage = try #require(response.usage)
    #expect(usage.promptTokens == 120)
    #expect(usage.completionTokens == 30)
    #expect(usage.totalTokens == 150)
    #expect(usage.cost == 0.0123)
    #expect(usage.isBYOK == false)
    #expect(usage.cachedTokens == 100)
    #expect(usage.cacheWriteTokens == 7)
    #expect(usage.reasoningTokens == 11)
    #expect(usage.upstreamInferenceCost == 0.01)
    #expect(usage.webSearchRequests == 2)
    #expect(usage.toolCallsExecuted == 3)

    let replay = try #require(response.assistantMessage)
    #expect(replay.toolCalls?.map(\.id) == ["call_a"])
    #expect(replay.reasoningDetails == response.reasoningDetails)
  }

  @Test("Citation ranges count Unicode scalars and must fit the text")
  func citationRangesAreUnicodeScalars() throws {
    // "é" as e + combining acute: 2 scalars, 1 Character.
    let body = #"""
      {"choices":[{"finish_reason":"stop","message":{"content":"éx",
        "annotations":[{"type":"url_citation","url_citation":{"url":"https://a.example","start_index":2,"end_index":3}},
                       {"type":"url_citation","url_citation":{"url":"https://b.example","start_index":2,"end_index":4}},
                       {"type":"url_citation","url_citation":{"url":"https://c.example","start_index":-1,"end_index":1}}]}}]}
      """#
    let response = try OpenRouterClient.decodeResponse(Data(body.utf8), statusCode: 200)
    #expect(response.citations.map(\.range) == [2..<3, nil, nil])
  }

  @Test("A mixed batch: object arguments become sorted JSON, empty becomes {}, no id is in neither list")
  func mixedCallBatch() throws {
    let body = #"""
      {"model":"vendor/m","choices":[{"finish_reason":"tool_calls","message":{"content":null,"tool_calls":[
        {"id":"call_1","type":"function","function":{"name":"one","arguments":"{\"a\":1}"}},
        {"id":"call_2","type":"function","function":{"name":"two","arguments":{"z":1,"a":{"y":2,"b":3}}}},
        {"type":"function","function":{"name":"noid","arguments":"{}"}},
        {"id":"call_4","function":{"name":"four","arguments":""}},
        {"id":"call_5","type":"function","function":{"name":"five","arguments":"{\"a\":"}},
        "not an object"
      ]}}],"usage":{"prompt_tokens":9,"completion_tokens":4,"total_tokens":13}}
      """#
    let response = try OpenRouterClient.decodeResponse(Data(body.utf8), statusCode: 200)
    #expect(
      response.functionCalls == [
        .init(id: "call_1", name: "one", arguments: #"{"a":1}"#),
        .init(id: "call_2", name: "two", arguments: #"{"a":{"b":3,"y":2},"z":1}"#),
        .init(id: "call_4", name: "four", arguments: "{}"),
      ])
    #expect(response.unfinishedFunctionCalls.map(\.id) == ["call_5"])
    #expect(response.firstChoice?.message?.toolCalls?.count == 5)
    #expect(response.text == nil)
    #expect(response.usage?.totalTokens == 13)
    #expect(response.functionCalls[1].argumentsJSON == ["z": 1, "a": ["y": 2, "b": 3]])
    #expect(response.functionCalls[0].output("done") == .tool(id: "call_1", content: "done"))
  }

  @Test("A call cut off by length (or a filter) is never runnable")
  func cutOffCallIsNotRunnable() throws {
    for reason in ["length", "content_filter", "error"] {
      let body = """
        {"choices":[{"finish_reason":"\(reason)","message":{"tool_calls":[
          {"id":"call_1","type":"function","function":{"name":"one","arguments":"{}"}}]}}]}
        """
      let response = try OpenRouterClient.decodeResponse(Data(body.utf8), statusCode: 200)
      #expect(response.functionCalls.isEmpty)
      #expect(response.unfinishedFunctionCalls.map(\.id) == ["call_1"])
      #expect(response.assistantMessage?.toolCalls == nil)
    }
  }

  @Test("An error object inside a 200 body throws, at top level or on a choice")
  func errorInsideSuccessBodyThrows() async throws {
    let topLevel = #"""
      {"error":{"code":502,"message":"Provider returned error","metadata":{"provider_name":"Prov","raw":"upstream"}}}
      """#
    let onChoice = #"""
      {"choices":[{"finish_reason":"error","error":{"code":"rate_limited","message":"slow down"},
        "message":{"content":"partial"}}]}
      """#
    do {
      _ = try OpenRouterClient.decodeResponse(Data(topLevel.utf8), statusCode: 200)
      Issue.record("expected an error")
    } catch let error as OpenRouterAPIError {
      #expect(error.code == "502")
      #expect(error.statusCode == nil)
      #expect(error.kind == .api)
      #expect(error.providerName == "Prov")
      #expect(error.message == "Provider returned error")
    }

    let transport = ScriptedReplies([.ok(onChoice)])
    do {
      _ = try await Self.client(transport).send(Self.request)
      Issue.record("expected an error")
    } catch let error as OpenRouterAPIError {
      #expect(error.kind == .rateLimit)
      #expect(error.code == "rate_limited")
      #expect(error.attempts == nil)
    }
  }

  @Test("decodeResponse of a stored 429 gives the error send throws, with retry-after")
  func decodesStoredHTTPError() throws {
    let body = #"{"error":{"code":429,"message":"Rate limit exceeded"}}"#
    do {
      _ = try OpenRouterClient.decodeResponse(
        Data(body.utf8), statusCode: 429, headers: ["retry-after": "7"])
      Issue.record("expected an error")
    } catch let error as OpenRouterAPIError {
      #expect(error.kind == .rateLimit)
      #expect(error.statusCode == 429)
      #expect(error.retryAfterSeconds == 7)
    }
  }

  @Test("A context-length error exposes its window and token count")
  func contextLengthNumbers() async throws {
    let body = #"""
      {"error":{"code":400,"message":"This endpoint's maximum context length is 131072 tokens. However, you requested about 140500 tokens (140000 of text input, 500 in the output)."}}
      """#
    let transport = ScriptedReplies([.http(status: 400, headers: [:], body: body)])
    do {
      _ = try await Self.client(transport).send(Self.request)
      Issue.record("expected an error")
    } catch let error as OpenRouterAPIError {
      #expect(error.statusCode == 400)
      #expect(error.contextWindow == 131072)
      #expect(error.contextTokenCount == 140500)
    }
    let other = OpenRouterAPIError(
      kind: .invalidRequest, message: "max_tokens: you requested 900 tokens, above the limit")
    #expect(other.contextWindow == nil)
    #expect(other.contextTokenCount == nil)
  }

  // MARK: - Retry

  static func retrying(_ log: SleepLog, now: Date = Date(timeIntervalSince1970: 1_000))
    -> OpenRouterRetryPolicy
  {
    var policy = OpenRouterRetryPolicy(maxRetries: 2, jitter: 0)
    policy.environment = RetryEnvironment(
      sleep: { await log.record($0) }, random: { 0 }, now: { now })
    return policy
  }

  @Test("503 then 200 succeeds on the second attempt")
  func retriesServiceUnavailable() async throws {
    let log = SleepLog()
    let transport = ScriptedReplies([
      .http(status: 503, headers: [:], body: #"{"error":{"message":"busy"}}"#), .ok(Self.successBody),
    ])
    let reply = try await Self.client(transport, retry: Self.retrying(log))
      .sendWithHTTPDetails(Self.request)
    #expect(reply.body.text == "Hi")
    #expect(reply.statusCode == 200)
    #expect(await transport.requests.count == 2)
    #expect(await log.waits == [0.5])
  }

  @Test("A 429 with Retry-After waits what the server asked")
  func honoursRetryAfter() async throws {
    let log = SleepLog()
    let transport = ScriptedReplies([
      .http(status: 429, headers: ["Retry-After": "3"], body: #"{"error":{"message":"slow"}}"#),
      .ok(Self.successBody),
    ])
    _ = try await Self.client(transport, retry: Self.retrying(log)).send(Self.request)
    #expect(await log.waits == [3])
    #expect(await transport.requests.count == 2)
  }

  @Test("A 401 is not retried, and the error says one attempt")
  func unauthorizedIsNotRetried() async throws {
    let log = SleepLog()
    let transport = ScriptedReplies([
      .http(status: 401, headers: [:], body: #"{"error":{"code":401,"message":"No auth"}}"#),
      .ok(Self.successBody),
    ])
    do {
      _ = try await Self.client(transport, retry: Self.retrying(log)).send(Self.request)
      Issue.record("expected an error")
    } catch {
      #expect((error as? OpenRouterAPIError)?.kind == .authentication)
      #expect(OpenRouterClient.attempts(of: error) == 1)
    }
    #expect(await transport.requests.count == 1)
    #expect(await log.waits.isEmpty)
  }

  @Test("Exhausted retries report every attempt; a dropped connection carries its count")
  func exhaustedRetriesCountAttempts() async throws {
    let log = SleepLog()
    let transport = ScriptedReplies([
      .failure(.networkConnectionLost), .failure(.networkConnectionLost),
      .failure(.networkConnectionLost),
    ])
    do {
      _ = try await Self.client(transport, retry: Self.retrying(log)).send(Self.request)
      Issue.record("expected an error")
    } catch {
      #expect((error as? URLError)?.code == .networkConnectionLost)
      #expect(OpenRouterClient.attempts(of: error) == 3)
    }
    #expect(await transport.requests.count == 3)
  }

  @Test("The deadline stops the loop: no wait or attempt runs past it")
  func deadlineStopsTheLoop() async throws {
    let now = Date(timeIntervalSince1970: 1_000)
    let log = SleepLog()
    let transport = ScriptedReplies([
      .http(status: 429, headers: ["Retry-After": "5"], body: #"{"error":{"message":"slow"}}"#),
      .ok(Self.successBody),
    ])
    let client = Self.client(transport, retry: Self.retrying(log, now: now))
    do {
      _ = try await client.send(Self.request, deadline: now.addingTimeInterval(2))
      Issue.record("expected an error")
    } catch {
      #expect((error as? OpenRouterAPIError)?.statusCode == 429)
      #expect(OpenRouterClient.attempts(of: error) == 1)
    }
    #expect(await log.waits.isEmpty)
    #expect(await transport.requests.count == 1)
    let sent = try #require(await transport.requests.first)
    #expect(sent.timeoutInterval <= 2)

    // A deadline already past: nothing is sent.
    let idle = ScriptedReplies([.ok(Self.successBody)])
    await #expect(throws: URLError.self) {
      _ = try await Self.client(idle, retry: Self.retrying(log, now: now))
        .send(Self.request, deadline: now)
    }
    #expect(await idle.requests.isEmpty)
  }

  @Test("By default a request is sent once and its error carries no attempt count")
  func defaultSendsOnce() async throws {
    let transport = ScriptedReplies([
      .http(status: 503, headers: [:], body: #"{"error":{"message":"busy"}}"#), .ok(Self.successBody),
    ])
    do {
      _ = try await Self.client(transport).send(Self.request)
      Issue.record("expected an error")
    } catch {
      #expect((error as? OpenRouterAPIError)?.statusCode == 503)
      #expect(OpenRouterClient.attempts(of: error) == nil)
    }
    #expect(await transport.requests.count == 1)
  }

  // MARK: - Descriptions

  @Test("Descriptions and mirrors show header names and ids, never a key or a header value")
  func descriptionsNeverCarrySecrets() async throws {
    let keySentinel = "sk-or-SENTINEL-KEY-0000"
    let valueSentinel = "SENTINEL-HEADER-VALUE"
    let key = AuthMode.apiKey(keySentinel)
    let relay = AuthMode.proxied(headers: ["X-Relay-Token": valueSentinel])
    let configuration = OpenRouterClient.Configuration(
      auth: .apiKey(keySentinel),
      baseURL: URL(string: "https://openrouter.ai/api/v1?token=\(valueSentinel)")!)
    let relayConfiguration = OpenRouterClient.Configuration(
      auth: relay, baseURL: URL(string: "https://relay.example/v1")!)

    let transport = ScriptedReplies([
      .http(status: 200, headers: ["Set-Cookie": valueSentinel, "X-Relay-Id": "r1"], body: Self.successBody)
    ])
    let reply = try await Self.client(transport).sendWithHTTPDetails(Self.request)
    #expect(reply.header("x-relay-id") == "r1")
    #expect(reply.header("set-cookie") == valueSentinel)

    var texts: [String] = []
    let values: [Any] = [key, relay, configuration, relayConfiguration, reply]
    for value in values {
      texts.append(String(describing: value))
      texts.append(String(reflecting: value))
      var dumped = ""
      dump(value, to: &dumped)
      texts.append(dumped)
    }
    for text in texts {
      #expect(!text.contains(keySentinel), "\(text)")
      #expect(!text.contains(valueSentinel), "\(text)")
    }
    #expect(texts.contains { $0.contains("X-Relay-Token") })
    #expect(texts.contains { $0.contains("Set-Cookie") })
    #expect(texts.contains { $0.contains("200") })
  }

  // MARK: - Models

  @Test("listModels goes through the transport and keeps max_completion_tokens and the raw entry")
  func listModelsKeepsRawEntry() async throws {
    let body = #"""
      {"data":[{"id":"vendor/model-a","name":"Model A","context_length":200000,
        "architecture":{"input_modalities":["text","image"],"output_modalities":["text"]},
        "pricing":{"prompt":"0.000001","completion":"0.000002"},
        "top_provider":{"context_length":200000,"max_completion_tokens":32000},
        "supported_parameters":["tools","max_tokens"],
        "hugging_face_id":"vendor/model-a-hf"}]}
      """#
    let transport = ScriptedReplies([.ok(body)])
    let models = try await Self.client(transport).listModels(headers: ["X-Extra": "1"])
    let model = try #require(models.first)
    #expect(model.id == "vendor/model-a")
    #expect(model.name == "Model A")
    #expect(model.contextLength == 200000)
    #expect(model.maxCompletionTokens == 32000)
    #expect(model.pricing?.prompt == "0.000001")
    #expect(model.pricing?.completion == "0.000002")
    #expect(model.supportedParameters == ["tools", "max_tokens"])
    #expect(model.inputModalities == ["text", "image"])
    #expect(model.outputModalities == ["text"])
    #expect(model.raw?.objectString("hugging_face_id") == "vendor/model-a-hf")
    let sent = try #require(await transport.requests.first)
    #expect(sent.url?.absoluteString == "https://openrouter.ai/api/v1/models")
    #expect(sent.httpMethod == "GET")
    #expect(sent.value(forHTTPHeaderField: "Authorization") == "Bearer sk-or-fixture")
    #expect(sent.value(forHTTPHeaderField: "X-Extra") == "1")
  }
}
