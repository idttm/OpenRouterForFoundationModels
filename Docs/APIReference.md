# API reference

Public surface of **OpenRouterForFoundationModels**, derived from package sources. Import once:

```swift
import OpenRouterForFoundationModels
// FoundationModels types (LanguageModelSession, Tool, @Generable, …) via:
import FoundationModels
```

`@_exported import OpenRouterAPI` re-exports transport-facing types used in the public bridge (`ProviderPreferences`, `OpenRouterPlugin`, `JSONValue`, and related Codable models).

> **OS 27.** Targets the released Foundation Models server-side language model API on iOS / macOS / visionOS / watchOS 27 (Xcode 27). The package remains an early 0.x release; see [Testing.md](./Testing.md) for verification results and limits.

---

## Core entry points

### `OpenRouterLanguageModel`

Server-side `LanguageModel` backed by OpenRouter Chat Completions.

| Member | Description |
| --- | --- |
| `model` | Underlying `OpenRouterModel` |
| `baseURL` | Default `https://openrouter.ai/api/v1` |
| `timeout` | Request timeout (default `120`) |
| `fallbackModels` | Extra model ids for OpenRouter fallback chain |
| `provider` | Optional `ProviderPreferences` |
| `fixedReasoning` | Fixed `OpenRouterReasoning?` (wins over framework hints) |
| `plugins` | OpenRouter server plugins |
| `appAttribution` | Optional referer / title headers |
| `strictCapabilities` | Default `true` — a request needing a capability the model's declared capabilities lack (tools, images, schema, fixed `reasoning:`) throws `LanguageModelError.unsupportedCapability`; framework reasoning hints are dropped quietly |
| `transport` | `OpenRouterTransportHandle?` — custom HTTP transport, `nil` = `URLSession` |
| `requestOptions` | `OpenRouterRequestOptions` — retries (on), `session_id`, prompt caching, structured output, image encoding |
| `uiConfiguration` | `ModelUIConfiguration` for the underlying model |
| `capabilities` | Foundation Models capability set from catalog flags |
| `executorConfiguration` | `OpenRouterExecutor.Configuration` |
| `authenticateIfNeeded()` | Reserved no-op |

**Initializers**

```swift
// From OpenRouterModel (or string-convertible id via ExpressibleByStringLiteral)
init(
  name: OpenRouterModel,
  auth: AuthMode,
  reasoning: OpenRouterReasoning? = nil,
  fallbackModels: [String] = [],
  provider: ProviderPreferences? = nil,
  plugins: [OpenRouterPlugin] = [],
  appAttribution: AppAttribution? = nil,
  strictCapabilities: Bool = true,
  baseURL: URL = OpenRouterLanguageModel.defaultBaseURL,
  timeout: TimeInterval = 120,
  transport: (any OpenRouterHTTPTransport)? = nil,
  requestOptions: OpenRouterRequestOptions = .default
)

// Raw id string → id-only model, capabilities .permissiveUnknown
init(name: String, auth: AuthMode, …, transport: (any OpenRouterHTTPTransport)? = nil,
     requestOptions: OpenRouterRequestOptions = .default)

// Catalog-backed; optional applySuggestedReasoning when reasoning is nil
init(
  catalogModel: OpenRouterModel,
  auth: AuthMode,
  reasoning: OpenRouterReasoning? = nil,
  applySuggestedReasoning: Bool = true,
  …
)
```

Conforms to `LanguageModel` with `Executor == OpenRouterExecutor`.

### `OpenRouterExecutor`

`LanguageModelExecutor` that POSTs streaming chat completions.

| Member | Description |
| --- | --- |
| `Configuration` | `Hashable` key: model, baseURL, auth, fallbacks, provider, reasoning, plugins, attribution, strict, timeout, transport, request options |
| `init(configuration:)` | Validates endpoint policy; uses the configuration's transport, else a `URLSession` client |
| `prewarm(model:transcript:)` | No-op |
| `respond(to:model:streamingInto:)` | Build → stream SSE → channel events |

Apps normally never construct the executor directly; the framework creates one per unique `Configuration`.

### `OpenRouterHTTPTransport`, `OpenRouterTransportHandle`

```swift
public protocol OpenRouterHTTPTransport: Sendable {
  func data(for request: URLRequest) async throws -> (Data, URLResponse)
  func bytes(for request: URLRequest) async throws -> (AsyncThrowingStream<UInt8, Error>, URLResponse)
}
```

Declared in `OpenRouterAPI` (re-exported), so one transport serves a session, `OpenRouterModelCatalog(…, transport:)` and `OpenRouterClient`. Pass one as `transport:` to any `OpenRouterLanguageModel` initializer. The model wraps it in an `OpenRouterTransportHandle` (hashed by identity) that rides in `OpenRouterExecutor.Configuration`, so the framework builds the normal executor with it. The transport receives the exact `URLRequest` OpenRouter would get (URL, headers including `Authorization`, JSON body).

### `ScriptedOpenRouterTransport` (`@_spi(Testing)`)

```swift
@_spi(Testing) import OpenRouterForFoundationModels

let transport = ScriptedOpenRouterTransport(replies: [
  .sse([#"{"choices":[{"delta":{"content":"hi"}}]}"#]),        // 200, data: frames + [DONE]
  .error(status: 429, body: #"{"error":{"message":"slow"}}"#, headers: ["Retry-After": "5"]),
])
let model = OpenRouterLanguageModel(name: "openai/gpt-5-mini", auth: .apiKey("test"), transport: transport)
let session = LanguageModelSession(model: model, tools: tools)
_ = try await session.respond(to: "…")
let first: [String: any Sendable] = try await transport.requestJSON(at: 0)
```

| Member | Description |
| --- | --- |
| `init(replies:)`, `enqueue(_:)` | Script replies, served in order |
| `Reply(statusCode:headers:body:)`, `.sse(_:headers:)`, `.error(status:body:headers:)` | One HTTP reply |
| `requests` / `requestBodies` | Every `URLRequest` / body the executor sent |
| `requestJSON(at:)` | Body of request *n* as a dictionary |
| `remainingReplyCount` | Replies not yet served |
| `RepliesExhausted` | Thrown when the executor asks for more replies than scripted |

Retries are on by default, so a script with one 429 / 408 / 5xx reply gets a second request (and `RepliesExhausted`) unless the model passes `requestOptions: .init(retry: .disabled)`.

## Request options

### `OpenRouterRequestOptions`

| Member | Default | Description |
| --- | --- | --- |
| `retry` | `.default` | `OpenRouterRetryPolicy` |
| `sessionID` | `nil` | `session_id` on every request of this model value (blank → none) |
| `promptCaching` | `.off` | `OpenRouterPromptCaching` |
| `structuredOutput` | `.default` | `OpenRouterStructuredOutput` |
| `images` | `.default` | `OpenRouterImageEncoding` |
| `stepPolicy` | `nil` | `OpenRouterStepPolicy`: tools, `tool_choice`, `parallel_tool_calls` and a one-off instruction per model request |

The options are part of `OpenRouterExecutor.Configuration`; values that change per conversation belong in request metadata.

### `OpenRouterStepPolicy`, `OpenRouterStepContext`, `OpenRouterStepDecision`

`OpenRouterStepPolicy { (context: OpenRouterStepContext) -> OpenRouterStepDecision in … }` is called once per request the executor builds (each tool round and the answer); a retry reuses the decision. Equal only to itself (identity, like `OpenRouterTransportHandle`); `decision(for:)` calls it.

| `OpenRouterStepContext` | Description |
| --- | --- |
| `stepIndex` | `0` for the first request after the latest prompt; +1 per model response since |
| `enabledToolNames` | The request's enabled tools, in order |
| `toolCalls` | `[ToolCall]` since the latest prompt, transcript order: `name`, `hasOutput`, `stepIndex` of the response that made it. Never arguments or outputs |
| `metadata` | The request's `metadata:` entries whose values are strings (others left out); the same on every step of a turn |

Create one policy and reuse it: a new policy is a new executor. Key per-conversation or per-turn state by a metadata value passed with each `respond` / `streamResponse` call.

| `OpenRouterStepDecision` | Default | Sends |
| --- | --- | --- |
| `tools` | `.all` | `.all`, `.only([names])` (enabled order kept, unknown names ignored), `.none` (no `tools`, no `tool_choice`) |
| `toolChoice` | `.fromGenerationOptions` | `.auto`, `.required`, `.none`, `.function(name)`; only with tools; `.function` for a tool not sent → no `tool_choice` |
| `parallelToolCalls` | `nil` | `parallel_tool_calls`, only when set and tools are sent |
| `instruction` | `nil` | A final system message for this request only (blank → none); never in the transcript |
| `.default` | | No change |

### `OpenRouterRequestMetadata`

Keys for `respond(…, metadata:)` / `streamResponse(…, metadata:)`; values are strings and win over the model's options.

| Key | Sends |
| --- | --- |
| `sessionID` (`"openrouter.session_id"`) | `session_id` — one conversation sticks to one provider and reuses its cache |
| `responseFormatName` (`"openrouter.response_format_name"`) | `response_format.json_schema.name` |

### `OpenRouterRetryPolicy`

| Member | Default | Description |
| --- | --- | --- |
| `maxRetries` | `2` | Retries after the first attempt; `0` = off |
| `initialBackoff` | `0.5` s | First computed wait; doubles per retry |
| `maxBackoff` | `4` s | Cap on one computed wait |
| `jitter` | `0.2` | A computed wait is shortened by up to this fraction |
| `maxServerDelay` | `10` s | Longest `Retry-After` / `X-RateLimit-Reset` wait still waited out; longer → `rateLimited` with `resetDate` |
| `maxTotalWait` | `12` s | All waits of one request together |
| `.default`, `.disabled` | | |

Declared in `OpenRouterAPI` (re-exported); also `OpenRouterClient.Configuration.retryPolicy` (default `.disabled` there), where the same statuses and a retryable `error` object in a 200 body are retried. On a session, retried only while nothing of the attempt reached the session: 429, 408, 502, 503, 504 (HTTP or in-stream before any delta), and `URLError` `.networkConnectionLost`, `.cannotConnectToHost`, `.cannotFindHost`, `.dnsLookupFailed` before a response. Never: other 4xx, 500, decoding failures, cancellation (a cancelled wait throws `CancellationError`). A retried step reports `OpenRouterUsageMetadata.attempts`; a mapped error after retries carries `OpenRouterErrorMetadata.attempts`.

### `OpenRouterPromptCaching`

| Member | Description |
| --- | --- |
| `isEnabled`, `ttl` (`.fiveMinutes` / `.oneHour`, `nil` = provider default) | `cache_control: {type: "ephemeral", ttl?}` |
| `cachesLatestUserMessage` | Also mark the last user message (default `true`) |
| `modelPrefixes` | Model id prefixes that get breakpoints; default `explicitBreakpointPrefixes` = `anthropic/`, `google/gemini`, `qwen/` |
| `.off`, `.automatic` | Off / system prompt + last user message for those families |
| `appliesTo(modelID:)` | Whether a request to that model gets breakpoints |

A breakpoint turns the message content into parts and sets `cache_control` on the last non-empty text part.

### `OpenRouterStructuredOutput`

| Member | Description |
| --- | --- |
| `strictness` | `.whenCompatible` (default: `strict: true` only for an object root whose every object lists all properties as required, no `allOf`/`oneOf`) or `.never` |
| `name` | `.fixed("response")` (default) or `.schemaName` (`GenerationSchema.name`); sanitized to `[A-Za-z0-9_-]{1,64}` |

Schemas keep their property order and the guides `minimum`, `maximum`, `minItems`, `maxItems`, `pattern`, `enum`; tool parameters keep their order too.

### `OpenRouterImageEncoding`

| Member | Default | Description |
| --- | --- | --- |
| `maxLongEdge` | `1568` | Long edge images are scaled down to; `nil` keeps the size |
| `format` | `.automatic` | JPEG for JPEG/HEIC sources and images over `pngMaxLongEdge`, else PNG; `.png` always PNG |
| `jpegQuality` | `0.8` | |
| `pngMaxLongEdge` | `768` | |
| `.default`, `.original` | | `.original` = full-size PNG (0.1.x) |

Encoded images are cached (32 entries / 24 MB, least recently used out) by a SHA-256 digest of pixels, orientation and settings.

---

## Auth & endpoints

### `AuthMode`

```swift
public enum AuthMode: Hashable, Sendable {
  case apiKey(String)
  case proxied(headers: [String: String])   // a relay with no headers: .proxied(headers: [:])
}
```

| Member | Description |
| --- | --- |
| `embedsClientSecret` | `true` when a non-empty API key is embedded |
| `sanitizedProxyHeaders` | Headers after `EndpointPolicy.sanitizeProxyHeaders` (empty for apiKey) |
| `description` / `debugDescription` / mirror | Fully redacted secrets (`<redacted N chars>`), header names only |

Declared in `OpenRouterAPI` (re-exported) and shared by the session path and `OpenRouterClient`. Equality compares full credential material (required for executor caching). Logging uses redacted descriptions only.

### `EndpointPolicy`

Shared baseURL and proxy-header rules.

| Member | Description |
| --- | --- |
| `trustedAPIKeyHosts` | `openrouter.ai`, `www.openrouter.ai` |
| `protectedHeaderNames` | `authorization`, hop-by-hop, cookie, content-length, … |
| `validateBaseURL(_:for:)` | Throws `OpenRouterError.invalidEndpoint` when disallowed (`OpenRouterClient` applies the same rule and throws `OpenRouterEndpointError`) |
| `isAllowedProxyURL(_:)` | HTTPS, or HTTP only for localhost / 127.0.0.1 / ::1 |
| `sanitizeProxyHeaders(_:)` | Strip CR/LF, drop protected / content-type / user-agent |

See [SECURITY.md](./SECURITY.md).

### `AppAttribution`

```swift
public struct AppAttribution: Sendable, Hashable {
  public var referer: String?   // HTTP-Referer
  public var title: String?     // X-OpenRouter-Title
  public init(referer: String? = nil, title: String? = nil)
}
```

---

## Model identity & catalog

### `OpenRouterModel`

| Property | Description |
| --- | --- |
| `id`, `name` | OpenRouter model id and display name |
| `contextLength` | Context window when known |
| `pricing` | Prompt / completion decimals |
| `capabilities` | Tools, guided, vision, video, audio, file, sampling, reasoning |
| `reasoning` | `ReasoningSupport?` from catalog |
| `supportedParameters` | Wire parameter names (e.g. `tools`) |
| `inputModalities` | e.g. `text`, `image` |
| `description` | Optional catalog blurb |
| `isFree` | Free detection result |
| `isCatalogBacked` | Built from `/models` descriptor |
| `maxCompletionTokens` | `top_provider.max_completion_tokens` from the catalog; `nil` for an id-only model |

**Capabilities**

```swift
OpenRouterModel.Capabilities(
  toolCalling, guidedGeneration, vision, video, audio,
  fileInput, samplingParams, reasoning
)
// .permissiveUnknown — what an id-only model gets: tools, guided output, images,
//                      sampling and reasoning are sent; OpenRouter decides
// .unknown — all false; authoritative when passed explicitly
//            (resolveIfPresent returns it for ids the catalog does not know)
```

**Shortcuts**

| Static | Id |
| --- | --- |
| `.auto` | `openrouter/auto` |
| `.free` | `openrouter/free` |

**Helpers**

| Member | Description |
| --- | --- |
| `detectFree(id:pricing:)` | `:free` suffix, `openrouter/free`, or zero prices |
| `features` / `supports(_:)` | `Set<ModelFeature>` |
| `suggestedReasoning` | Default effort / enabled when advertised |
| `uiConfiguration` | `ModelUIConfiguration` snapshot |

`ExpressibleByStringLiteral` → `OpenRouterModel(id:)`.

`init(id:…:isCatalogBacked:)` (the 0.3 initializer, `maxCompletionTokens` `nil`) and `init(id:…:isCatalogBacked:maxCompletionTokens:)` (that parameter required) are separate overloads, so the 0.3 initializer still exists as a declaration.

`capabilities` defaults to `nil` in `init(id:…)`: an id-only model gets `.permissiveUnknown`. Capabilities passed explicitly and catalog-derived capabilities are authoritative for the strict gates.

### `OpenRouterModelCatalog` (actor)

| Member | Description |
| --- | --- |
| `defaultBaseURL` | `https://openrouter.ai/api/v1` |
| `defaultCacheTTL` | `3600` seconds |
| `init(auth:baseURL:cacheTTL:appAttribution:)` | Over `URLSession` (the 0.3 initializer). Throws if endpoint policy fails |
| `init(auth:baseURL:cacheTTL:appAttribution:transport:)` | The same over your own transport (required), so a relay host uses its own networking |
| `refresh(force:)` | Fetch or return cache; single-flight |
| `models()` | Cached list |
| `freeModels()` | `matching: .free` |
| `models(for:)` | `ModelUseCase` preset |
| `models(matching:)` | Custom `ModelFilter` |
| `model(id:)` | Cache lookup |
| `resolve(id:refreshIfNeeded:)` | Catalog entry or throw `ModelCatalogError` |
| `resolveIfPresent(id:refreshIfNeeded:)` | Soft only for unknown/empty; rethrows transport errors |

### `ModelFilter`

Predicate fields: `query`, `freeOnly`, `requiresTools`, `requiresGuidedGeneration`, `requiresVision`, `requiresFileInput`, `requiresReasoning`, `requiresAllFeatures`, `requiresAnyFeature`, `maxPromptPrice`, `minContextLength`.

| Static / factory | Meaning |
| --- | --- |
| `.free` | Free only |
| `.freeWithTools` | Free + tools |
| `.freeWithReasoning` | Free + reasoning |
| `.for(_: ModelUseCase)` | Use-case filter |
| `matches(_:)` | Evaluate against a model |

### `ModelUseCase`

| Case | Filter |
| --- | --- |
| `.freeChat` | All free |
| `.freeAgent` | Free + tools |
| `.freeReasoning` | Free + reasoning |
| `.freeMultimodal` | Free + any of vision/video/audio |
| `.freeStructured` | Free + guided generation |
| `.freeFiles` | Free + native file modality |
| `.custom(ModelFilter)` | Arbitrary |

### `ModelFeature`

`toolCalling`, `guidedGeneration`, `vision`, `video`, `audio`, `fileInput`, `reasoning`, `sampling` — with `shortLabel` for UI chips (`Tools`, `JSON`, …).

### `ModelUIConfiguration`

Snapshot for pickers and settings: free flag, feature sets, reasoning controls (`showReasoningControls`, `effortOptions`, `defaultEffort`, mandatory, token budget), and booleans (`supportsTools`, vision, video, audio, file, guided). `featureLabels` builds badge strings.

### `ModelCatalogError`

| Case | When |
| --- | --- |
| `.unknownModel(id:)` | Id missing after optional refresh |
| `.catalogEmpty` | No cache and no successful load |

---

## Reasoning

### Sampling and transcript preservation

Seeded `GenerationOptions.samplingMode` maps to OpenRouter `seed` when sampling is enabled for the model. Seeds through `Int.max` are forwarded exactly; larger `UInt64` values throw `OpenRouterError.unsupportedCapability`. A seed is not a guarantee of deterministic provider output.

OpenRouter reasoning blocks are retained in `Transcript.Reasoning.metadata["openrouter.reasoning_details"]` and replayed with the assistant turn. Preserve this metadata when persisting or editing transcripts. Opaque provider blocks are not portable across arbitrary model switches. Image attachments are normalized to their declared orientation before PNG encoding.

See [Testing.md](Testing.md) for current contract coverage.

### `OpenRouterReasoning`

```swift
public enum OpenRouterReasoning: Sendable, Hashable {
  case effort(Effort)
  case maxTokens(Int)
  case enabled
  case disabled
}

public enum Effort: String, CaseIterable {
  case max, xhigh, high, medium, low, minimal, none
}
```

Resolution policy (internal `ReasoningPolicy`): fixed config wins over framework hints; efforts clamp to catalog `supportedEfforts`; mandatory reasoning cannot be disabled under `strictCapabilities`. Details: [Architecture.md](./Architecture.md#reasoning-policy).

---

## Errors

### `OpenRouterError`

Apps should handle this type and Foundation Models’ `LanguageModelError` — never package-internal `APIError`.

| Case | Meaning |
| --- | --- |
| `.missingOrInvalidCredential` | Missing / rejected API key |
| `.insufficientCredits` | Payment / credits |
| `.fallbacksExhausted(message:)` | Fallback chain failed |
| `.unsupportedCapability(String)` | A request option OpenRouter cannot take (e.g. a seed outside Int64). Capability gates throw `LanguageModelError.unsupportedCapability` and carry this case in their metadata |
| `.invalidEndpoint(String)` | baseURL / auth policy violation |
| `.http(status:message:)` | HTTP failure (sanitized message) |
| `.emptyStream` | SSE finished with no usable content |
| `.notFound(message:)` | 404 |
| `.permission(message:)` | 403 |
| `.upstream(message:)` | Generic upstream / transport |

`OpenRouterError.sanitize(_:)` redacts credential-shaped substrings (`sk-or-…`, Bearer tokens, etc.).

`ErrorMapper` (internal) maps to Foundation Models errors wherever the SDK has a case:

| Source | Public error |
| --- | --- |
| Tools / images / schema / fixed reasoning the model lacks (strict) | `LanguageModelError.unsupportedCapability` (`capability` = `.toolCalling` / `.vision` / `.guidedGeneration` / `.reasoning`) |
| 429 / rate-limit codes | `LanguageModelError.rateLimited` — `resetDate` from `Retry-After` (seconds or HTTP date), else `X-RateLimit-Reset` |
| 408, timeout codes, `URLError.timedOut` | `LanguageModelError.timeout` |
| `finish_reason: content_filter`; 403 with moderation metadata (`reasons` / `flagged_input`) | `LanguageModelError.guardrailViolation` (reasons and provider in metadata; flagged text is not copied) |
| Context length | `LanguageModelError.contextSizeExceeded` (sizes not parsed: `0`) |
| 401 / 402 / other 403 / 404 / 5xx / network | `OpenRouterError` as before |
| `URLError.cancelled` | `CancellationError` |

Every `LanguageModelError` the package throws carries `OpenRouterErrorMetadata` keys in its `metadata`:

| Key / accessor | Value |
| --- | --- |
| `underlyingError` / `error.openRouterError` | The `OpenRouterError` this failure corresponds to (e.g. `.http(status: 429, …)`) |
| `statusCode` / `error.openRouterStatusCode` | HTTP status, or the numeric in-stream error code |
| `errorCode` | OpenRouter / provider error code text |
| `retryAfterSeconds` | `Retry-After` seconds (rate limits) |
| `moderationReasons`, `providerName` | Moderation details (guardrail violations) |
| `attempts` | HTTP attempts (`Int`) when the request was retried before failing |

## Usage and cost

`OpenRouterUsageMetadata` holds the usage-metadata keys and two helpers. Measured Foundation Models behaviour: `session.usage` sums token counts over every step (tool rounds included) but keeps no metadata; `response.usage` is the last step's usage only. So each step reports its own figures and the last step of a turn carries the turn total.

| Key | Where | Value |
| --- | --- | --- |
| `cost` | usage metadata + the step's transcript entry | This step's cost (`Double`) |
| `turnCost` | usage metadata | Every step since the last prompt, this one included |
| `upstreamCost` | usage metadata | `cost_details.upstream_inference_cost` |
| `isBYOK` | usage metadata + entry | `Bool` |
| `cacheWriteTokens` | usage metadata | Prompt-cache tokens written |
| `model`, `generationID` | usage metadata + entry | Served model id, OpenRouter generation id |
| `attempts` | usage metadata + entry | HTTP attempts (`Int`), only when the step was retried; `attempts(from:)` reads it (1 when absent) |

```swift
let response = try await session.respond(to: "…")
OpenRouterUsageMetadata.costOfTurn(from: response.usage)      // all tool rounds of this turn
OpenRouterUsageMetadata.totalCost(in: session.transcript)    // session total (untrimmed transcript)
session.usage.input.totalTokenCount                          // tokens, summed by the framework
```

A tool step reports on its `Transcript.ToolCalls` entry (the first call's metadata) and creates no empty response entry; a text step reports on its `Transcript.Response`.

---

## Without a session: `OpenRouterClient` (module and product `OpenRouterAPI`)

One Chat Completions request in, one decoded response out, with no Foundation Models dependency. Re-exported by `OpenRouterForFoundationModels`; depend on the `OpenRouterAPI` product to use it alone. Guide: README, "Without a session".

### `OpenRouterClient`

| Member | Description |
| --- | --- |
| `init(configuration:session:)`, `init(configuration:transport:)` | On `URLSession`, or on any `OpenRouterHTTPTransport` |
| `send(_:headers:deadline:)` | `POST {baseURL}/chat/completions` (non-streamed) → `OpenRouterChatResponse` |
| `sendWithHTTPDetails(_:headers:deadline:)` | The same → `OpenRouterHTTPReply<OpenRouterChatResponse>` (body, `statusCode`, `headers`, `header(_:)`) |
| `urlRequest(for:streaming:headers:)` | The exact `URLRequest` `send` sends (URL, headers, body bytes) |
| `decodeResponse(_:from:)`, `decodeResponse(_:statusCode:headers:)` (static) | Decode a reply the host fetched itself, exactly as `send` does, errors included |
| `listModels(headers:)` | `GET {baseURL}/models` → `[OpenRouterModelDescriptor]`, through the client's transport; never retried. Read row by row: a row without an id is skipped, a field of an unexpected type is `nil` for its row |
| `attempts(of:)`, `attemptsUserInfoKey` (static) | HTTP attempts of a retried call, from `OpenRouterAPIError.attempts` or a `URLError`'s `userInfo` |

Every path checks `Configuration.validate()` first and throws `OpenRouterEndpointError` before anything is built or sent. Per-request `headers` are sanitised like proxy headers and cannot replace `Authorization`, `Content-Type` or `User-Agent`. `deadline` bounds the whole call (attempts and waits); each attempt's `timeoutInterval` is cut to the time left, an attempt still in flight at the deadline is cancelled and the call throws `URLError(.timedOut)` at once, and a reply that arrives after it is refused the same way. An `error` object in a 200 body reads the response's `Retry-After` / `X-RateLimit-Reset` like an HTTP error.

### `OpenRouterClient.Configuration`

| Member | Default | Description |
| --- | --- | --- |
| `auth` (`Auth` = `AuthMode`) | | `.apiKey` (OpenRouter's host over HTTPS only; an empty key sends no `Authorization`), `.proxied(headers:)` (a relay: HTTPS or loopback HTTP, no key; `[:]` for none) |
| `baseURL` | `defaultBaseURL` = `https://openrouter.ai/api/v1` | API root |
| `appAttribution` | `nil` | `HTTP-Referer` / `X-OpenRouter-Title` |
| `retryPolicy` | `.disabled` | `OpenRouterRetryPolicy` for `send` / `sendWithHTTPDetails` |
| `validate()` | | Throws `OpenRouterEndpointError` |

`description`, `debugDescription` and the mirror print the redacted auth mode, the base URL without user info or query, and the retry count.

### `OpenRouterChatRequest`

`Codable`, `Hashable`. Fields: `model`, `messages`, `stream` (set by the client), `temperature`, `topP`, `topK`, `maxTokens` / `maxCompletionTokens` (send one), `maxToolCalls`, `stop`, `seed`, `tools`, `toolChoice` (`OpenRouterToolChoice`: `.auto`, `.disabled` (`"none"`), `.required`, `.function(name:)`), `parallelToolCalls`, `responseFormat` (`OpenRouterResponseFormat`: `.jsonObject`, `.jsonSchema(name:strict:schema:)`), `models`, `route`, `provider` (`ProviderPreferences`), `plugins`, `reasoning` (`OpenRouterReasoningConfig`: `effort` (`.max` … `.minimal`, `.disabled` for `"none"`), `maxTokens`, `exclude`, `enabled`), `user`, `sessionID`. `encodedBody()` returns the bytes the client sends: sorted keys, every unset field omitted, schemas in their `x-order` property order. `init(encodedBody:)` decodes a body losslessly: encode → decode → encode gives equal bytes, schema property order included (a plain `JSONDecoder` keeps every value but writes schemas sorted, since Foundation hands objects over unordered); an entry a typed case cannot reproduce decodes raw.

| Type | Cases / members |
| --- | --- |
| `OpenRouterMessage` | `role` (`Role`: `.system`, `.user`, `.assistant`, `.tool`, or any string), `content`, `name`, `toolCallID`, `toolCalls`, `reasoning`, `reasoningDetails`, `cacheControl`, `raw`; `.system(_:)`, `.user(_:)` (text or parts), `.assistant(_:)`, `.tool(id:content:)`, `.raw(_:)` |
| `OpenRouterMessageContent` | `.text(String)`, `.parts([OpenRouterContentPart])`, `textValue` |
| `OpenRouterContentPart` | `.text(text:)`, `.imageURL(url:detail:)` (`https:` or `data:` URL), `.raw(JSONValue)` |
| `OpenRouterToolCall` | `id`, `type`, `function` (`name`, `arguments`) — an assistant message's replayed call |
| `OpenRouterCacheControl` | `type` (`"ephemeral"`), `ttl` |
| `OpenRouterTool` | `.function(OpenRouterFunctionTool)`, `.webSearch(OpenRouterWebSearchTool)`, `.server(type:parameters:)`, `.raw(JSONValue)`; `functionTool` |
| `OpenRouterFunctionTool` | `init(name:description:parameters:strict:)`; `strict` `nil` writes no key |
| `OpenRouterWebSearchTool` | `{"type":"openrouter:web_search","parameters":{…}}`: `engine`, `mode`, `maxUses`, `maxTotalResults`, `maxResults`, `maxCharacters`, `userLocation` (`city`, `region`, `country`; sent as `approximate`), `allowedDomains`, `excludedDomains` |

### `OpenRouterChatResponse`

`id`, `model` (the model that served it), `choices` (`Choice`: `index`, `message`, `rawFinishReason`, `finishReason`, `nativeFinishReason`, `error`), `usage`, `error`. Lenient: an unknown annotation, content part or tool-call type, or a malformed `usage`, never fails the response. Conveniences, on the response (first choice) and on each `Choice`:

| Member | Description |
| --- | --- |
| `text`, `refusal` | The message text (string content, or joined text parts) and `refusal` |
| `finishReason` (`OpenRouterFinishReason`: `.stop`, `.length`, `.toolCalls`, `.contentFilter`, `.error`, `.other`), `rawFinishReason`, `nativeFinishReason` | Why it ended |
| `functionCalls` | `[OpenRouterFunctionCall]` safe to run: id and name present, choice not ended by `length` / `content_filter` / error, arguments a complete JSON object (`""` → `{}`, an object → its sorted JSON text with every number exact) |
| `unfinishedFunctionCalls` | Calls with an id that must not run (cut off, `arguments` absent or `null` (their `arguments` is `""`), not a complete object, or an integer of more than 38 digits); a call without an id is in neither list |
| `assistantMessage` | The assistant turn to replay: text, the runnable calls, `reasoning_details` as received |
| `citations` | `[OpenRouterCitation]`: `url_citation` annotations, one per URL in the order received |
| `reasoningDetails` | `reasoning_details` as received |

| Type | Members |
| --- | --- |
| `OpenRouterResponseMessage` | `role`, `content`, `refusal`, `toolCalls` (`OpenRouterResponseToolCall`: `index`, `id`, `type`, `name`, `arguments`), `reasoning`, `reasoningDetails`, `annotations` (`OpenRouterAnnotation`: `type`, `url`, `title`, `content`, `startIndex`, `endIndex`, `publishedDate`, `raw`) |
| `OpenRouterFunctionCall` | `id`, `name`, `arguments`, `argumentsJSON`, `toolCall`, `output(_:)` (a `tool` message) |
| `OpenRouterCitation` | `url`, `title`, `content`, `publishedDate` (first of `published_date`, `publishedDate`, `date`, as received), `range` (Unicode scalars of the choice's text; `nil` unless it fits — the live API's own unit is not verified in this repository), `startIndex`, `endIndex` (as sent) |
| `OpenRouterUsage` | `promptTokens` (or `input_tokens`), `completionTokens` (or `output_tokens`), `totalTokens`, `cost`, `isBYOK`, `cachedTokens`, `cacheWriteTokens`, `reasoningTokens`, `upstreamInferenceCost`, `webSearchRequests` (`server_tool_use`), `toolCallsExecuted` (`server_tool_use_details`) |
| `OpenRouterResponseError` | `message`, `code` (text), `metadata` — an `error` object in a 200 body; the client throws it |
| `OpenRouterHTTPReply<Body>` | `body`, `statusCode`, `headers`, `header(_:)`; prints status and header names only |

### `OpenRouterAPIError`

`Error`, `Codable`. `kind` (`invalidRequest`, `authentication`, `permission`, `notFound`, `rateLimit`, `insufficientCredits`, `paymentRequired`, `contextLength`, `timeout`, `contentFilter`, `api`, `other`), `message`, `statusCode` (`nil` for an error in a 200 body), `code` (text, never taken for a status), `metadata` and `providerName`, `retryAfterSeconds`, `resetDate`, `attempts`, `contextWindow` / `contextTokenCount` (parsed from a context-length message, plain or grouped: `128000`, `128,000`, `128 000`, `128_000`; `nil` rather than a wrong number). Thrown for an HTTP error and for an `error` object at the top level or on a choice of a 200 body.

### `OpenRouterEndpointError`

A refused configuration (key to a non-OpenRouter host or over HTTP, relay over non-loopback HTTP, URL with user info). Nothing was sent.

### `OpenRouterModelDescriptor`

`id`, `name`, `created`, `description`, `contextLength`, `architecture` (`inputModalities`, `outputModalities`, …), `pricing` (`prompt`, `completion`, … as OpenRouter's strings), `topProvider` (`maxCompletionTokens`, …), `supportedParameters`, `reasoning`, `raw` (the entry as received; a field of an unexpected type is `nil` and stays in `raw`); shortcuts `maxCompletionTokens`, `inputModalities`, `outputModalities`.

---

## Re-exported OpenRouterAPI types

Commonly used from app code:

### `ProviderPreferences`

Routing object: `order`, `allowFallbacks`, `requireParameters`, `dataCollection` (`.allow` / `.deny`), `zdr`, `only`, `ignore`, `quantizations`, `sort` (`.price` / `.throughput` / `.latency`), `maxPrice`, throughput/latency preferences.

### `OpenRouterPlugin`

Server plugins:

| Static | Id |
| --- | --- |
| `.web` | `web` |
| `.fileParser` | `file-parser` |
| `.responseHealing` | `response-healing` |
| `.contextCompression` | `context-compression` |
| `.web(maxResults:)` | `web` + `max_results` option |

### `JSONValue`

Recursive JSON enum for plugin options and schema bridging: `.null`, `.bool`, `.number`, `.string`, `.array`, `.object`, plus literal conformances and `encoded` / `parsed` helpers.

---

## Internal pipeline types (not public API)

These are package-internal but important for architecture docs and tests:

| Type | Role |
| --- | --- |
| `RequestBuilder` | Transcript → `OpenRouterChatRequest` |
| `EventTranslator` | SSE `StreamChunk` → generation channel events |
| `ReasoningPolicy` | Fixed / framework / catalog → wire `reasoning` |
| `ErrorMapper` | `OpenRouterAPIError` / `URLError` → `LanguageModelError` / `OpenRouterError` |
| `GenerationEventSink` / `TranslatedEvent` | Test-friendly channel abstraction; events inspectable by value |
| `ReasoningDetailsMerger` | Merges streamed `reasoning_details` fragments by `index` |

See [Architecture.md](./Architecture.md).

---

## Session usage (Apple API)

This package does not wrap session construction. Typical patterns with the released OS 27 SDK:

### Single-model session

```swift
let session = LanguageModelSession(model: openRouterModel)
let session = LanguageModelSession(model: openRouterModel, tools: tools, instructions: "…")
```

### Dynamic Profiles session

Using the `useDeepModel` session property defined in [DynamicProfiles.md](./DynamicProfiles.md):

```swift
// Dynamic Profile body must produce one active branch (if/else)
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

// Initialized with LanguageModelSession(profile:)
let session = LanguageModelSession(profile: AssistantProfiles(standard: standard, deep: deep))

// Profile activation through SessionPropertyValues
session.properties.useDeepModel = true
```

Keep a single `LanguageModelSession` alive across turns to retain chat history and transcript. Note that the demo app's `ProfilesView` creates a fresh session per request and does not demonstrate retained chat in the UI. For complete guidance, see [DynamicProfiles.md](./DynamicProfiles.md).

For verified platform compatibility and testing evidence, see [Testing.md](./Testing.md).

---

## Related docs

- [GettingStarted.md](./GettingStarted.md)
- [DynamicProfiles.md](./DynamicProfiles.md)
- [SECURITY.md](./SECURITY.md)
- [CatalogAndFreeModels.md](./CatalogAndFreeModels.md)
- [Migration.md](./Migration.md)
- [Testing.md](./Testing.md)
