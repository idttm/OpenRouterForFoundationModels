# OpenRouter for Foundation Models

[![License](https://img.shields.io/badge/license-Apache%202.0-blue.svg)](LICENSE)
[![Platforms](https://img.shields.io/badge/platforms-iOS%20%7C%20macOS%20%7C%20visionOS%20%7C%20watchOS%2027-lightgrey.svg)](Package.swift)
[![Swift](https://img.shields.io/badge/Swift-6.2+-orange.svg)](Package.swift)

Use **any OpenRouter model** as a server-side language model through Apple’s [Foundation Models](https://developer.apple.com/documentation/foundationmodels) framework.

The package conforms OpenRouter to the framework’s `LanguageModel` protocol, so you drive it with the same `LanguageModelSession` API you use for Apple’s on-device model — `respond(to:)`, streaming, guided generation, and tool calling work the same way.

Unlike a single-provider bridge, OpenRouter is a **router**: pick any model id, load a live catalog for in-app pickers, set provider preferences, model fallbacks, and reasoning effort.

> **OS 27.** Targets the released Foundation Models server-side language model API on iOS / macOS / visionOS / watchOS **27**. Requires **Xcode 27**. The package remains an early **0.x** release; see [compatibility evidence](Docs/Testing.md) for tested platforms and limits.

## Requirements

- iOS 27 / macOS 27 / visionOS 27 / watchOS 27
- Xcode 27
- An [OpenRouter](https://openrouter.ai) API key for development (use a proxy in production)

## Installation

```swift
dependencies: [
  .package(url: "https://github.com/idttm/OpenRouterForFoundationModels.git", from: "0.4.0")
]
```

```swift
import FoundationModels
import OpenRouterForFoundationModels
```

Only the client, without Foundation Models? Depend on the `OpenRouterAPI` product and `import OpenRouterAPI` (see [Without a session](#without-a-session)).

## Quick start

```swift
let model = OpenRouterLanguageModel(
  name: "anthropic/claude-sonnet-5",
  auth: .apiKey(ProcessInfo.processInfo.environment["OPENROUTER_API_KEY"] ?? ""),
  reasoning: .effort(.high)
)

let session = LanguageModelSession(model: model)
let response = try await session.respond(to: "Plan a 4-day trip to Buenos Aires.")
print(response.content)
```

A model given only by its id allows tools, reasoning, structured output and images: the request goes out and OpenRouter decides. Capabilities from the catalog, or passed explicitly, are authoritative: with `strictCapabilities` (the default) a request that needs a capability they lack throws `LanguageModelError.unsupportedCapability` before any network call.

Full walkthrough (free models, auth modes, env key): **[Docs/GettingStarted.md](Docs/GettingStarted.md)**.  
Documentation index: **[Docs/README.md](Docs/README.md)**.

## Free models, pickers, and dynamic config

Hand-typing a free id like `google/gemma-4-26b-a4b-it:free` does **not** tell you whether tools or reasoning work. The catalog does.

### 1) List free models by use case

```swift
let catalog = try OpenRouterModelCatalog(auth: .apiKey(key))
try await catalog.refresh()

// Presets
let freeChat      = await catalog.models(for: .freeChat)       // all free
let freeAgents    = await catalog.models(for: .freeAgent)      // free + tools
let freeReasoning = await catalog.models(for: .freeReasoning)  // free + reasoning
let freeVision    = await catalog.models(for: .freeMultimodal) // free + image/video/audio

// Or compose a filter
let free = await catalog.models(matching: .free)
let freeJSON = await catalog.models(
  matching: ModelFilter(freeOnly: true, requiresGuidedGeneration: true)
)
```

Free detection: zero prompt+completion price, id suffix `:free`, or `openrouter/free`.

### 2) User selects a model → drive UI from catalog truth

```swift
let chosen = freeAgents[index]
let ui = chosen.uiConfiguration

// Settings sheet
if ui.showReasoningControls {
  // Picker: ui.effortOptions, default ui.defaultEffort
}
// Badges: ui.featureLabels  // ["Tools", "Reasoning", …]
// Disable tool UI when !ui.supportsTools
// Show file attach only when ui.supportsFileInput
// (OpenRouter `file-parser` plugin is separate — enable explicitly if you need PDFs on text-only models)

let sessionModel = OpenRouterLanguageModel(
  catalogModel: chosen,
  auth: .apiKey(key),
  reasoning: .effort(userPickedEffort), // or omit to use suggestedReasoning
  applySuggestedReasoning: true
)
let session = LanguageModelSession(model: sessionModel)
```

### 3) Hand-typed free id → resolve first

```swift
// Honest capabilities
let resolved = try await catalog.resolve(id: "google/gemma-4-26b-a4b-it:free")
// Soft: unknown id → conservative capabilities (tools/reasoning off until known)
// Transport / auth failures still throw
let soft = try await catalog.resolveIfPresent(id: typedByUser)

let model = OpenRouterLanguageModel(catalogModel: resolved, auth: .apiKey(key))
```

Raw `OpenRouterLanguageModel(name: "…:free", …)` works too: an id-only model sends tools, reasoning and schemas and lets OpenRouter answer (a model without tool support then fails upstream). Resolve first when the UI must be honest about what a model can do. A resolved model's capabilities are authoritative: with `strictCapabilities` (default **true**) unsupported tools, images, structured output or a fixed `reasoning:` throw `LanguageModelError.unsupportedCapability` early instead of failing as opaque upstream errors. `resolveIfPresent` returns `.unknown` (nothing allowed) for ids the catalog does not know.

Keep the catalog actor shared across the app. For a **single fixed model**, create `OpenRouterLanguageModel` + `LanguageModelSession` once. To **swap models mid-conversation** without dropping transcript, use Apple’s Dynamic Profiles (below).

## Dynamic Profiles (Apple)

[Dynamic Profiles](https://developer.apple.com/documentation/foundationmodels) (OS 27) let a **single** `LanguageModelSession` switch **model**, **instructions**, **tools**, and generation modifiers (temperature, thinking effort, tool-calling mode) without restarting the chat.

This package does **not** reimplement Profiles — it only supplies `LanguageModel` values. Any profile that accepts `model(_: some LanguageModel)` can take `OpenRouterLanguageModel` the same way it takes `SystemLanguageModel` or other providers.

### How it fits together

```text
LanguageModelSession  (Apple — transcript, tools, profiles)
        │
        ├── Profile "local"      → SystemLanguageModel()          free, private
        ├── Profile "free-agent" → OpenRouterLanguageModel(free)  free OpenRouter + tools
        └── Profile "deep-paid"  → OpenRouterLanguageModel(paid)  paid OpenRouter + high effort
```

### Recommended flow with free catalog

1. `catalog.refresh()` and pick models with honest capabilities (`.freeAgent`, `.freeReasoning`, …).
2. Build one `OpenRouterLanguageModel` **per profile** (each may differ in id, `reasoning`, plugins, `provider`).
3. Declare profiles: instructions + tools + `.model(...)` + modifiers.
4. Start a session from the dynamic profile; activate the right profile as the task changes.

### Example: switch models in one session

A Dynamic Profile body must produce **one active profile**. Use a session property
and an `if`/`else` to select it. Resolve the two model configurations from the
catalog before constructing the profile.

```swift
import FoundationModels
import OpenRouterForFoundationModels

private enum DeepModeKey: SessionPropertyKey {
  static var defaultValue: Bool { false }
}

extension SessionPropertyValues {
  var useDeepModel: Bool {
    get { self[DeepModeKey.self] }
    set { self[DeepModeKey.self] = newValue }
  }
}

struct AssistantProfiles: LanguageModelSession.DynamicProfile {
  let standard: OpenRouterLanguageModel
  let deep: OpenRouterLanguageModel

  @SessionProperty(\.useDeepModel) var useDeepModel

  var body: some LanguageModelSession.DynamicProfile {
    if useDeepModel {
      LanguageModelSession.Profile {
        Instructions("You are a careful analyst. Prefer accuracy.")
      }
      .model(deep)
      .reasoningLevel(.deep)
    } else {
      LanguageModelSession.Profile {
        Instructions("Keep answers concise.")
      }
      .model(standard)
    }
  }
}

func twoTurns(
  standard: OpenRouterLanguageModel,
  deep: OpenRouterLanguageModel
) async throws {
  // Keep this session alive across turns to preserve its transcript.
  let session = LanguageModelSession(
    profile: AssistantProfiles(standard: standard, deep: deep)
  )
  let first = try await session.respond(to: "Suggest a project idea.")
  print(first.content)
  session.properties.useDeepModel = true
  let second = try await session.respond(to: "Analyze the risks of that idea.")
  print(second.content)
}
```

`.reasoningLevel(.deep)` is a hint: a model that does not advertise reasoning ignores it.
A fixed `reasoning:` on a model value takes precedence over this profile hint.
The demo's Profiles screen demonstrates profile construction; its requests start
fresh sessions, so use the retained-session pattern above for a continuing chat.

### What works well

| Concern | Behavior |
| --- | --- |
| OpenRouter in a Profile | Yes — `OpenRouterLanguageModel` is a `LanguageModel` |
| Free catalog + Profiles | Use `uiConfiguration` so a free profile never enables tools/reasoning “blindly” |
| Mid-session model switch | Transcript stays on the session; each turn uses the active profile’s model |
| Reasoning effort | Profile `.reasoningLevel` / framework hints → our reasoning policy; **fixed** `reasoning:` on `OpenRouterLanguageModel` still wins when set |
| Client tools | Session/profile tools (device) |
| OpenRouter plugins (`web`, `file-parser`) | Configured on **each** `OpenRouterLanguageModel` instance, not on the Apple Profile |

### Caveats

1. **Cross-provider transcript** — Switching local ↔ OpenRouter (or free ↔ paid) keeps one transcript, but reasoning blobs and tool formats may not replay perfectly across providers. Prefer related models for multi-step tool turns, or keep agent turns on one backend.
2. **One model value per profile config** — Different plugins / fallbacks / fixed effort ⇒ different `OpenRouterLanguageModel` instances.
3. **Executor cache** — Our executor is keyed by `Configuration` (model id, auth, reasoning, provider, …). Profile switches to a new config create a new executor; that is expected.
4. **Skills** — Apple’s higher-level Skills package builds on Dynamic Profiles. This package does not implement Skills; pass OpenRouter models into any Skill/Profile that takes `LanguageModel`.
5. **SDK updates** — Re-run the offline session compatibility tests when upgrading Xcode.

### Minimal alternative (no Profiles)

If you do not need mid-session swaps, keep the simple path:

```swift
let model = OpenRouterLanguageModel(catalogModel: chosen, auth: auth)
let session = LanguageModelSession(model: model, tools: tools, instructions: "…")
```

Escalate by creating a **new** session with another model when context size or quality demands it (try on-device → catch → OpenRouter).

More detail: [Docs/DynamicProfiles.md](Docs/DynamicProfiles.md).

## Reasoning effort

```swift
// Fixed on the model value (wins over framework per-request hints)
OpenRouterLanguageModel(name: id, auth: auth, reasoning: .effort(.xhigh))
OpenRouterLanguageModel(name: id, auth: auth, reasoning: .maxTokens(8000))
OpenRouterLanguageModel(name: id, auth: auth, reasoning: .disabled)
```

Effort is clamped to each model’s `reasoning.supportedEfforts` from the catalog. Models that hide chain-of-thought still accept effort; visible reasoning text may be empty.

## Errors

Failures arrive as Foundation Models errors wherever the SDK has a case, so code written for Apple's models handles OpenRouter the same way:

| Failure | Thrown as |
| --- | --- |
| Tools / images / schema / fixed reasoning the model's capabilities lack | `LanguageModelError.unsupportedCapability` |
| 429 | `LanguageModelError.rateLimited` (`resetDate` from `Retry-After`) |
| 408, timeouts | `LanguageModelError.timeout` |
| `content_filter`, moderation 403 | `LanguageModelError.guardrailViolation` |
| Context too long | `LanguageModelError.contextSizeExceeded` |
| Bad key, no credits, other 403/404, 5xx, network | `OpenRouterError` |

Each `LanguageModelError` from this package still carries its OpenRouter details: `error.openRouterError` (the `OpenRouterError` it corresponds to) and `error.openRouterStatusCode`. Keys are listed in `OpenRouterErrorMetadata`.

### Retries

Requests are retried **before any content reaches the session** (on by default, two retries): 429 (waiting out `Retry-After` / `X-RateLimit-Reset` up to 10 s), 408, 502, 503, 504, the same codes inside an HTTP 200 stream before any delta, and a connection lost before the first byte. Waits back off exponentially with jitter, 12 s in total at most. Nothing is retried after the first text, reasoning or tool-call delta (no duplicated output), on other 4xx, on 500, or after cancellation. A longer server wait fails at once as `rateLimited` with its `resetDate`.

```swift
OpenRouterLanguageModel(name: id, auth: auth, requestOptions: .init(retry: .disabled))
OpenRouterLanguageModel(name: id, auth: auth, requestOptions: .init(retry: .init(maxRetries: 4, maxTotalWait: 30)))
OpenRouterUsageMetadata.attempts(from: response.usage)   // 1 unless the step was retried
```

A scripted test that expects a single 429/5xx to fail should pass `retry: .disabled` (or script the extra replies).

## Usage and cost

`session.usage` sums token counts over every step of the session, tool rounds included. Cost travels in usage metadata (`OpenRouterUsageMetadata`):

```swift
let response = try await session.respond(to: "Find a flight and book it.")   // several tool rounds
let turnCost = OpenRouterUsageMetadata.costOfTurn(from: response.usage)      // every round of this turn
let spent = OpenRouterUsageMetadata.totalCost(in: session.transcript)       // whole session
```

Foundation Models keeps no metadata in `session.usage` and reports only the last step in `response.usage`, so the last step of each turn carries the turn total, and every step records its cost on its transcript entry.

## Prompt caching and sticky routing

Give each conversation a `session_id` so its requests stick to one provider and reuse its prompt cache, and turn on `cache_control` breakpoints for the families that need explicit ones (Anthropic; Gemini and Qwen take them too). OpenAI, DeepSeek, Grok and others cache on their own.

```swift
let model = OpenRouterLanguageModel(name: "anthropic/claude-sonnet-5", auth: auth,
                                    requestOptions: .init(promptCaching: .automatic))
try await session.respond(to: prompt,
                          metadata: [OpenRouterRequestMetadata.sessionID: conversationID])
```

`.automatic` marks the system prompt (tool definitions sit before it in the cached prefix) and the last user message. A model-wide `requestOptions.sessionID` also works, but it keys the executor, so prefer the per-request metadata for per-conversation ids. Cache reads arrive as `response.usage.input.cachedTokenCount`, writes as `OpenRouterUsageMetadata.cacheWriteTokens`.

## Structured output and images

Schemas keep their declared property order (Foundation Models' `x-order` is written as the order of `properties`, never sent), and guides become JSON Schema keywords: ranges → `minimum`/`maximum`, counts → `minItems`/`maxItems`, patterns → `pattern`, choices → `enum`. `strict: true` is sent only when strict mode accepts the schema (every property required; Foundation Models leaves optional properties out of `required`), otherwise `strict: false`. The format is named `"response"` unless you choose: `structuredOutput: .init(name: .schemaName)` or `.fixed("trip_plan")`, or per request `metadata: [OpenRouterRequestMetadata.responseFormatName: "trip_plan"]`.

Images are scaled to a 1568 px long edge and sent as JPEG (quality 0.8) when they are photos or larger than 768 px, PNG otherwise; each image is encoded once and cached by a digest of its pixels, so history replayed every turn is not re-encoded. `requestOptions: .init(images: .original)` restores full-size PNG.

## Per-step policy

Foundation Models sends one request per model step (each tool round and the answer), all with the session's tools and `GenerationOptions`. A step policy changes that per request: which enabled tools are offered, `tool_choice`, `parallel_tool_calls`, and a one-off instruction sent as a final system message (never stored in the transcript).

```swift
let policy = OpenRouterStepPolicy { step in
  // Past six steps: ask for the answer, with no tools.
  if step.stepIndex >= 6 { return OpenRouterStepDecision(tools: .none) }
  // After a read: offer only the read tools, one call at a time.
  if step.toolCalls.contains(where: { $0.name.hasPrefix("read_") && $0.hasOutput }) {
    return OpenRouterStepDecision(
      tools: .only(step.enabledToolNames.filter { $0.hasPrefix("read_") }),
      parallelToolCalls: false,
      instruction: "Answer from what you have read; other tools are unavailable now."
    )
  }
  return .default
}
let model = OpenRouterLanguageModel(name: "openai/gpt-5-mini", auth: auth,
                                    requestOptions: .init(stepPolicy: policy))
```

The policy sees `stepIndex` (0 for the first request after the latest prompt, one more per model response), the enabled tool names, this turn's tool calls (name, whether its output came back, the step that made it) — names only, never arguments or outputs — and the request's string `metadata`. It runs once per request; a retry reuses the decision. A policy only removes tools: with none left the request sends no `tools` and no `tool_choice`, and `.function(name)` for a tool that is not sent falls back to no `tool_choice`. `toolChoice: .fromGenerationOptions` (the default) keeps what `GenerationOptions.toolCallingMode` asks for.

Create ONE policy and reuse it: it is compared by identity and keys the executor like the transport, so a new policy per turn means a new executor per turn. Keep per-conversation or per-turn state in your own store, keyed by a metadata value you pass with each call; every step of that turn sees it:

```swift
let policy = OpenRouterStepPolicy { step in
  guard let turn = step.metadata["myapp.turn"], turns.answerNow(turn) else { return .default }
  return OpenRouterStepDecision(tools: .none)   // `turns` is your own Sendable store
}
try await session.respond(to: prompt, metadata: ["myapp.turn": turnID])
```

## Benchmarks

On an agentic benchmark from a production iOS assistant app (19 hard multi-step
requests, 16 connector requests, 39 everyday requests), the package with a
per-step policy matched the app's hand-written agent loop on the same model.
Per-run results, cost basis and caveats are in **[Docs/Benchmarks.md](Docs/Benchmarks.md)**.
[`Examples/AgentBenchmark`](Examples/AgentBenchmark/README.md) is a runnable
version with 20 invented scenarios. Run it with your own key
(`swift run AgentBenchmark`); it has offline smoke tests (`swift test`).

## Without a session

`OpenRouterClient` sends one Chat Completions request and returns the decoded response. Use it where a `LanguageModelSession` does not fit: function tools whose calls your code runs, a short completion without tools, a request with OpenRouter's server-side web search. It is re-exported by `OpenRouterForFoundationModels`; to use it alone, without Foundation Models, depend on the `OpenRouterAPI` product and `import OpenRouterAPI`.

```swift
import OpenRouterAPI

let client = OpenRouterClient(configuration: .init(auth: .apiKey(apiKey)))

let reply = try await client.send(
  OpenRouterChatRequest(
    model: "google/gemma-4-26b-a4b-it:free",
    messages: [.user("Name three prime numbers.")],
    maxCompletionTokens: 200
  )
)
print(reply.text ?? "", reply.model ?? "", reply.usage?.totalTokens ?? 0)
```

The client checks where a request goes before it builds or sends anything, with the same rule and the same `AuthMode` as a session: `.apiKey` is sent only to `https://openrouter.ai`; a relay is the other mode, `.proxied(headers:)`, which sends the relay's own headers (sanitised) and no key from the package, over HTTPS (or plain HTTP to `localhost`, `127.0.0.1` or `::1`). A relay that needs no headers of its own is `.proxied(headers: [:])`. Anything else throws `OpenRouterEndpointError`, and nothing is sent.

```swift
let relayed = OpenRouterClient(
  configuration: .init(
    auth: .proxied(headers: ["X-App-Token": relayToken]),
    baseURL: URL(string: "https://api.example.com/openrouter/v1")!
  )
)
```

`send` and `sendWithHTTPDetails` send once by default. To retry a 429, a 408, 502, 503 or 504, a retryable `error` object in a 200 body, or a lost connection, set the same retry policy a session uses, and bound the whole call with a deadline if you need one:

```swift
let patient = OpenRouterClient(
  configuration: .init(auth: .apiKey(apiKey), retryPolicy: .default)
)
do {
  _ = try await patient.send(request, deadline: Date.now.addingTimeInterval(20))
} catch {
  print(OpenRouterClient.attempts(of: error) ?? 1)
}
```

The deadline bounds every attempt too: one still in flight at the deadline is cancelled and the call throws `URLError(.timedOut)` at once, and a reply that arrives after it is refused the same way. A rate limit inside a 200 body waits what the response's `Retry-After` asks, like an HTTP 429.

An HTTP error and an `error` object inside a 200 body (top level or on a choice) both throw `OpenRouterAPIError` (`kind`, `statusCode`, `code`, `message`, `metadata` and `providerName`, `retryAfterSeconds`, `resetDate`, `attempts`; `contextWindow` and `contextTokenCount` when a context-length message states them, plain or grouped: `128000`, `128,000`, `128 000`, `128_000`; any other form is `nil`, never a smaller number).

### Host-run tools

`functionCalls` holds only the calls that are safe to run: a call with an id and a name, in a choice that did not end by `length`, `content_filter` or an error, whose arguments are a complete JSON object (an empty `arguments` string is `{}`; arguments sent as an object are their JSON text with every number exactly as received). A call whose `arguments` is absent or `null`, or holds an integer too long to keep exactly (more than 38 digits), is not run. Anything else with an id is in `unfinishedFunctionCalls`; a call without an id is in neither list and is never given one. `assistantMessage` is the assistant turn to send back: its text, the runnable calls and `reasoning_details` as received.

```swift
let lookup = OpenRouterFunctionTool(
  name: "lookup_order",
  description: "Looks up an order by number.",
  parameters: [
    "type": "object",
    "properties": ["number": ["type": "string"]],
    "required": ["number"],
  ]
)
var request = OpenRouterChatRequest(
  model: "openai/gpt-5-mini",
  messages: [.system("Answer from the order system."), .user("Where is order 1042?")],
  tools: [.function(lookup)],
  toolChoice: .auto
)
var response = try await client.send(request)
while let assistant = response.assistantMessage, !response.functionCalls.isEmpty {
  request.messages.append(assistant)
  for call in response.functionCalls {
    request.messages.append(call.output(try await runTool(call.name, call.arguments)))
  }
  response = try await client.send(request)
}
if !response.unfinishedFunctionCalls.isEmpty {
  // Cut off (finish reason `length`, a filter, an error): never run them.
  throw StopReason.unfinished(response.rawFinishReason)
}
print(response.text ?? "")
```

### Hosted web search with citations

```swift
let searched = try await client.send(
  OpenRouterChatRequest(
    model: "openai/gpt-5-mini",
    messages: [.user("What changed in the tide tables this week?")],
    tools: [
      .webSearch(
        OpenRouterWebSearchTool(
          maxResults: 5,
          userLocation: .init(city: "Bristol", country: "GB"),
          excludedDomains: ["example.net"]
        )
      )
    ],
    maxToolCalls: 2
  )
)
for citation in searched.citations {
  print(citation.url, citation.title ?? "", citation.publishedDate ?? "", citation.range as Any)
}
print(searched.usage?.webSearchRequests ?? 0, searched.usage?.cost ?? 0)
```

Citations are the message's `url_citation` annotations, one per URL in the order received. `range` counts Unicode scalars of the choice's `text` and is `nil` when the span does not fit it; which unit OpenRouter's `start_index` / `end_index` count in is not verified here, so each citation also carries them as sent (`startIndex`, `endIndex`). Any other server tool is `.server(type:parameters:)`, and any other entry `.raw(JSONValue)`. A decoded request keeps every message, content part and tool entry exactly: one that a typed case cannot reproduce stays raw.

### Send it yourself

When the operating system may suspend the app before a reply arrives, hand the request to a background `URLSession` and decode the reply after a relaunch. `urlRequest(for:)` returns exactly what `send` would send (URL, headers, body bytes); `decodeResponse` decodes the reply exactly as `send` would, errors included:

```swift
let urlRequest = try client.urlRequest(for: request)
let bodyFile = FileManager.default.temporaryDirectory.appending(path: "request.json")
try urlRequest.httpBody?.write(to: bodyFile)
backgroundSession.uploadTask(with: urlRequest, fromFile: bodyFile).resume()

// Later, with the bytes, status and headers the background session delivered:
do {
  let response = try OpenRouterClient.decodeResponse(data, statusCode: status, headers: headers)
  print(response.text ?? "")
} catch let error as OpenRouterAPIError {
  print(error.kind, error.statusCode ?? 0, error.retryAfterSeconds ?? 0)
}
```

### Behind a relay

`sendWithHTTPDetails` returns the response with the HTTP status and response headers, so a host reads its relay's own headers (`reply.header("X-Relay-Quota")`); printing the reply shows the status and header names, never header values. `listModels()` returns `OpenRouterModelDescriptor`s (context length, `maxCompletionTokens`, pricing, supported parameters, modalities, and the entry's `raw` JSON) through the client's transport; a row without an id is skipped and a field of an unexpected type is `nil` for its row, so one bad entry never costs the whole list. `OpenRouterModelCatalog(auth:baseURL:transport:)` takes your own transport too. Request bodies are encoded with sorted keys: equal requests are equal bytes (`OpenRouterChatRequest.encodedBody()`), and `OpenRouterChatRequest(encodedBody:)` reads such a body back with its schemas' property order, so it encodes to the same bytes again.

## Testing your app without a network

Pass a transport to any `OpenRouterLanguageModel` initializer. The framework still builds the real executor, so your tests see the exact request JSON (tool schemas, `tool_call_id`s, reasoning) and can script any reply:

```swift
@_spi(Testing) import OpenRouterForFoundationModels

let transport = ScriptedOpenRouterTransport(replies: [
  .sse([#"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_1","type":"function","function":{"name":"weather","arguments":"{\"city\":\"Oslo\"}"}}]},"finish_reason":"tool_calls"}]}"#]),
  .sse([#"{"choices":[{"delta":{"content":"Sunny."},"finish_reason":"stop"}]}"#]),
])
let model = OpenRouterLanguageModel(name: "openai/gpt-5-mini", auth: .apiKey("test"), transport: transport)
let session = LanguageModelSession(model: model, tools: [WeatherTool()])
_ = try await session.respond(to: "Weather in Oslo?")
let second = try await transport.requestJSON(at: 1)   // assistant tool_calls + tool result
```

Production code can implement `OpenRouterHTTPTransport` too (custom networking); the executor still applies the endpoint policy and headers.

## Authentication

```swift
// Development — key from env or Keychain; baseURL must stay on openrouter.ai
.apiKey("sk-or-…")

// Production — your relay adds the OpenRouter key server-side
.proxied(headers: ["X-App-Token": token])
// + baseURL: URL(string: "https://api.yourapp.com/openrouter")!
```

Security details (endpoint policy, header sanitization): [Docs/SECURITY.md](Docs/SECURITY.md).

## Example CLI

```sh
OPENROUTER_API_KEY=sk-or-… swift run OpenRouterExample --list
OPENROUTER_API_KEY=sk-or-… swift run OpenRouterExample --list --free
OPENROUTER_API_KEY=sk-or-… swift run OpenRouterExample --list --use-case agent
OPENROUTER_API_KEY=sk-or-… swift run OpenRouterExample --inspect --model google/gemma-4-26b-a4b-it:free
OPENROUTER_API_KEY=sk-or-… swift run OpenRouterExample --model google/gemma-4-26b-a4b-it:free --effort high "Hello"
```

## iOS demo (OpenRouterDemo)

Full-matrix **iOS 27** reference app — catalog pickers, streaming chat, client tools, guided generation, Dynamic Profiles, plugins, provider prefs.

```sh
open Examples/DemoApp/OpenRouterDemo.xcodeproj
# Run on an iOS 27 simulator/device. Save your OpenRouter key in Settings (Keychain).
```

See [Examples/DemoApp/README.md](Examples/DemoApp/README.md) and [Docs/DemoApp.md](Docs/DemoApp.md).  
When the package or Foundation Models SDK changes, follow [Docs/MAINTENANCE.md](Docs/MAINTENANCE.md) so demo + docs stay aligned ([Docs/FeatureMatrix.md](Docs/FeatureMatrix.md)).

## Package layout

| Target | Role |
| --- | --- |
| `OpenRouterAPI` | Public Chat Completions client (`OpenRouterClient`), request/response/error types, `AuthMode`, transport, retry policy; also a library product |
| `OpenRouterForFoundationModels` | `LanguageModel` / `LanguageModelExecutor` bridge |
| `OpenRouterExample` | CLI for list / inspect / stream |
| `Examples/DemoApp` | **OpenRouterDemo** iOS 27 reference app (Xcode project) |

## Documentation

Start at **[Docs/README.md](Docs/README.md)** (full table of contents).

| Doc | Topic |
| --- | --- |
| [Docs/GettingStarted.md](Docs/GettingStarted.md) | Install, first session, free models, auth |
| [Docs/APIReference.md](Docs/APIReference.md) | Public types, methods, errors |
| [Docs/SECURITY.md](Docs/SECURITY.md) | EndpointPolicy, AuthMode, proxy vs apiKey |
| [Docs/Architecture.md](Docs/Architecture.md) | Pipeline, catalog, reasoning policy |
| [Docs/CatalogAndFreeModels.md](Docs/CatalogAndFreeModels.md) | Free filters, resolve, UI config |
| [Docs/DynamicProfiles.md](Docs/DynamicProfiles.md) | Apple Dynamic Profiles + OpenRouter |
| [Docs/Migration.md](Docs/Migration.md) | strictCapabilities, resolveIfPresent, free models |
| [Docs/DemoApp.md](Docs/DemoApp.md) | iOS demo map (tabs → APIs) |
| [Docs/FeatureMatrix.md](Docs/FeatureMatrix.md) | Capability checklist (package ↔ demo ↔ docs) |
| [Docs/Testing.md](Docs/Testing.md) | Offline / live suites and commands |
| [Docs/Benchmarks.md](Docs/Benchmarks.md) | Agent benchmark results and how to reproduce them |
| [Docs/MAINTENANCE.md](Docs/MAINTENANCE.md) | Keep package, demo, and docs in sync |
| [Docs/Publishing.md](Docs/Publishing.md) | Maintainer release checklist |

Also: [CONTRIBUTING.md](CONTRIBUTING.md) · [SECURITY.md](SECURITY.md) (vulnerability reporting)

## Testing

Requires Xcode 27 and a macOS 27 host.

```sh
swift build
swift test   # live tests skip unless OPENROUTER_API_KEY is set
```

See [Docs/Testing.md](Docs/Testing.md) for platform builds and optional live tests.

## Privacy

Traffic leaves the device. Prefer `provider: .init(zdr: true, dataCollection: .deny)` when your product requires stricter routing. Document cloud processing to users.

## Security

See [SECURITY.md](SECURITY.md) for how to report vulnerabilities. Operational security (auth modes, endpoint policy, proxy vs API key): [Docs/SECURITY.md](Docs/SECURITY.md).

## License

Apache-2.0
