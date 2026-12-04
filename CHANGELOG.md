# Changelog

All notable changes to this project are documented here.

## 0.4.0 — Unreleased

The Chat Completions client under the bridge becomes a public API, for requests that are not a `LanguageModelSession` turn: host-run function tools, a short completion, OpenRouter's server-side web search with its citations, and a request a host sends itself (a background `URLSession` upload) and decodes later. The session path is unchanged: its request bytes and behaviour are those of 0.3.1.

### Added

- A library product `OpenRouterAPI`: the client alone, without Foundation Models. `OpenRouterForFoundationModels` still re-exports it.
- `OpenRouterClient`: `send(_:headers:deadline:)` → `OpenRouterChatResponse`; `sendWithHTTPDetails(_:headers:deadline:)` → `OpenRouterHTTPReply` (the response, HTTP status and response headers, for a host behind a relay); `urlRequest(for:streaming:headers:)` (exactly what `send` sends) and the static `decodeResponse(_:from:)` / `decodeResponse(_:statusCode:headers:)` (exactly what `send` decodes, errors included); `listModels(headers:)` → `[OpenRouterModelDescriptor]` through the client's transport. Configured with `OpenRouterClient.Configuration` (`auth`, `baseURL`, `appAttribution`, `retryPolicy`). The stream stays package level.
- One endpoint rule for the client and the session path, with the session's `AuthMode`: `.apiKey` goes only to `openrouter.ai` / `www.openrouter.ai` over HTTPS; `.proxied(headers:)` is the relay mode (the host's headers, sanitised as before, no key from the package; HTTPS or loopback HTTP); a relay without headers of its own is `.proxied(headers: [:])`. `send`, `sendWithHTTPDetails`, `urlRequest(for:)` and `listModels` check it before anything is built or sent and throw `OpenRouterEndpointError`; `Configuration.validate()` checks it up front.
- `OpenRouterChatRequest` (`Codable`, sorted-key bytes, `encodedBody()`): everything the session's request had, plus `max_completion_tokens`, `max_tool_calls`, and `tools` of four kinds (`OpenRouterTool`): `.function(OpenRouterFunctionTool)` with an optional `strict` (`nil` writes no key), `.webSearch(OpenRouterWebSearchTool)` for `openrouter:web_search` (`engine`, `mode`, `max_uses`, `max_total_results`, `max_results`, `max_characters`, an approximate `user_location`, `allowed_domains`, `excluded_domains`), `.server(type:parameters:)` for any other server tool, and `.raw(JSONValue)`. Messages (`OpenRouterMessage`): system, user (text or parts: text, image URL including `data:` URLs), assistant (replaying `tool_calls` and `reasoning_details`), tool (`tool_call_id`). `OpenRouterChatRequest(encodedBody:)` decodes a body losslessly: encode → decode → encode gives equal bytes, a schema's property order included (a plain `JSONDecoder` keeps every value, but Foundation hands objects over unordered, so its schemas are written sorted). `tool_choice` `"none"` is `OpenRouterToolChoice.disabled` and reasoning effort `"none"` is `OpenRouterReasoningConfig.Effort.disabled`, so neither can be read as `Optional.none` (which would send nothing). A message, content part or tool entry a typed case cannot reproduce decodes raw (`OpenRouterMessage.raw`, `OpenRouterContentPart.raw`, `OpenRouterTool.raw`).
- `OpenRouterChatResponse`: `text`, `refusal`, `finishReason` (`OpenRouterFinishReason`) and `rawFinishReason`, `nativeFinishReason`, the served `model`, `id`, `reasoningDetails` as received, `assistantMessage` for replay; per choice too. An unknown annotation type, content part or tool-call type never fails the decode.
- `functionCalls` returns only calls safe to run: an id and a name, a choice that did not end by `length`, `content_filter` or an error, arguments that are a complete JSON object (object-valued arguments decode as their sorted JSON text with every number exactly as received, an integer of more than 38 digits making the call unfinished; an `arguments` string that is empty is `{}`; a call whose `arguments` is absent or `null` is unfinished). Other calls with an id are in `unfinishedFunctionCalls`; a call without an id is in neither list and is never given one. `OpenRouterFunctionCall.toolCall` and `output(_:)` build the next request's messages.
- `citations` (`OpenRouterCitation`): `url_citation` annotations, one per URL in the order received, with `title`, `content`, the publication date as received (`published_date`, `publishedDate` or `date`), `startIndex` / `endIndex` as sent, and `range` in Unicode scalars of the choice's text (`nil` unless it fits; the live API's unit is not verified in this repository).
- `OpenRouterUsage`: prompt / completion / total tokens (`input_tokens` / `output_tokens` accepted), `cost`, `isBYOK`, cached and cache-write tokens, reasoning tokens, upstream inference cost, `webSearchRequests` (`server_tool_use`) and `toolCallsExecuted` (`server_tool_use_details`).
- `OpenRouterAPIError` (public): `kind`, `statusCode`, `code`, `message`, `metadata` and `providerName`, `retryAfterSeconds`, `resetDate`, `attempts`, and `contextWindow` / `contextTokenCount` when a context-length message states them. Thrown for an HTTP error and for an `error` object inside a 200 body, at the top level or on a choice; both read the response's `Retry-After` / `X-RateLimit-Reset`, so a retry waits what the server asked. `contextWindow` / `contextTokenCount` read a whole number, plain or grouped (`128000`, `128,000`, `128 000`, `128_000`); any other form is `nil`.
- Opt-in retries for `send` and `sendWithHTTPDetails`: `Configuration.retryPolicy` takes the session's `OpenRouterRetryPolicy` (default `.disabled`, one attempt), and `deadline:` bounds the whole call: an attempt still in flight at the deadline is cancelled and the call throws `URLError(.timedOut)` at once, and a reply that arrives after it is refused the same way. With retries on, the error carries the attempt count (`OpenRouterAPIError.attempts`, `OpenRouterClient.attempts(of:)`).
- `OpenRouterModelDescriptor`: id, name, context length, `maxCompletionTokens`, pricing, supported parameters, input / output modalities, and `raw`, the entry as received. The list is read row by row: a row without an id is skipped and the others are kept in order; a field of an unexpected type is `nil` for its row (still in `raw`). The catalog reads the list the same way.
- `OpenRouterModelCatalog(auth:baseURL:cacheTTL:appAttribution:transport:)`: a catalog on the host's own transport. `OpenRouterModel.maxCompletionTokens` from the catalog, and `OpenRouterModel.init(…, maxCompletionTokens:)`. Both are new overloads: the 0.3 initializers `OpenRouterModelCatalog.init(auth:baseURL:cacheTTL:appAttribution:)` and `OpenRouterModel.init(id:…:isCatalogBacked:)` keep their exact signatures.

### Changed

- `AuthMode`, `AppAttribution`, `OpenRouterRetryPolicy` and `OpenRouterHTTPTransport` moved from `OpenRouterForFoundationModels` into `OpenRouterAPI`; `OpenRouterForFoundationModels` re-exports them, so code that imports it compiles unchanged. `OpenRouterTransportHandle` is itself an `OpenRouterHTTPTransport`.
- `AuthMode`, `OpenRouterClient.Configuration` and `OpenRouterHTTPReply` print header names, the status and ids only, never a key or a header value, in `description`, `debugDescription` and the mirror `dump` and debuggers read (`AuthMode` gained a `customMirror`).
- The user agent is `OpenRouterForFoundationModels/0.4.0 (Swift)`.

### Tests

- New suites `PublicClientTests` (the endpoint rule on every public path, the relay's headers, `urlRequest(for:)` against what `send` sends, each request wire piece and the lossless round trip, a full decoded response, a mixed call batch, cut-off calls, errors inside a 200 body, retries with an injected sleep and a deadline, secret-free descriptions, `listModels` with `max_completion_tokens` and the raw entry) and `CatalogTransportTests`.
- `PublicClientReviewTests` (calls without arguments, a model list with bad rows, exact integers in object-valued arguments, a late or stuck attempt at the deadline, a rate limit inside a 200, schema order after a round trip, `.disabled`, grouped context numbers) and `InitializerCompatibilityTests` (the 0.3 initializers as function values, a catalog list with bad rows).
- Three existing tests read the request's tools through `OpenRouterTool.functionTool` (`tools` is now a list of tool kinds); their expectations are unchanged. Existing tests that wrote the package-level `ToolChoice.none` or `AuthMode.none` now write `.disabled` and `.proxied(headers: [:])`.

## 0.3.1 — Unreleased

A patch for the 27.2 SDKs: no transcript content is left out of a request without an error any more. No API change; with 0.3.0 code and a transcript without the new content, the request bodies are the same.

### Fixed

- A `Transcript.Entry.data` entry (new in the iOS / macOS 27.2 SDKs) was dropped from the request without an error. A data entry of plain text or JSON (UTF-8) is now sent as assistant text in its place in the conversation, joined to the assistant message of its turn like a response; any other content type throws `LanguageModelError.unsupportedTranscriptContent` naming the entry. A data entry is a value the model produced (`DataEntryRepresentable`), so it is sent with the assistant role.
- A `Transcript.Attachment.data` attachment in a prompt is sent as text when it is plain text or JSON, and throws `unsupportedTranscriptContent` otherwise; before, it was dropped. (The framework still refuses data attachments before they reach the model, since the package does not opt into any data attachment type.)
- A transcript entry or prompt attachment of a kind this version does not know (a later SDK) throws `unsupportedTranscriptContent` instead of being dropped.
- The two compiler warnings about the unhandled `.data` cases are gone. The new cases are compiled only against SDKs whose FoundationModels module is 2.1.14 or later (`canImport(FoundationModels, _version: 2.1.14)`, the 27.2 SDKs); an older SDK, which has no such cases, skips them.

### Changed

- The user agent is `OpenRouterForFoundationModels/0.3.1 (Swift)`.

### Docs

- The free-model examples use `google/gemma-4-26b-a4b-it:free`; `tencent/hy3:free` is no longer in OpenRouter's model list.
- `Docs/Benchmarks.md`: agent benchmark results against a hand-written agent loop (per-run pass rates, cost basis, latency, caveats), and `Examples/AgentBenchmark`, a runnable benchmark with 20 invented scenarios, a per-step policy, per-category pass rate, tokens, cost and latency, and offline smoke tests. The library's products are unchanged.

## 0.3.0 — 2026-10-22

A per-step policy: each model request of a turn (every tool round and the answer) can offer its own tools, set its own `tool_choice` and `parallel_tool_calls`, and carry a one-off instruction. Additive; 0.2.0 code compiles unchanged and, without a policy, sends the same request bodies.

### Added

- `OpenRouterRequestOptions.stepPolicy` (`OpenRouterStepPolicy?`, default `nil`; also an `init` parameter). `OpenRouterStepPolicy` wraps a Sendable closure `(OpenRouterStepContext) -> OpenRouterStepDecision`, compared by identity like `OpenRouterTransportHandle`. The executor calls it once per request it builds; a retry of that request reuses the decision.
- `OpenRouterStepContext`: `stepIndex` (0 for the first request after the transcript's latest prompt, +1 per model response since), `enabledToolNames` (in order), `toolCalls` since that prompt (`name`, `hasOutput`, the `stepIndex` that made the call; names only, never arguments or outputs) and `metadata`, the request's string metadata entries (the `metadata:` of `respond` / `streamResponse`; other values left out). Create one policy and reuse it — a new policy is a new executor — and key per-conversation or per-turn state by a metadata value passed with each call.
- `OpenRouterStepDecision` (`.default` = no change):
  - `tools`: `.all`, `.only([String])` (the enabled tools with these names, in enabled order; unknown names ignored) or `.none`. A policy never adds a tool that is not enabled. With no tools left the request sends neither `tools` nor `tool_choice`.
  - `toolChoice`: `.fromGenerationOptions` (default, as before), `.auto`, `.required`, `.none` or `.function(name)`. Sent only with tools; `.function` naming a tool that is not sent falls back to no `tool_choice` instead of an error.
  - `parallelToolCalls`: `parallel_tool_calls`, sent only when set and the request sends tools.
  - `instruction`: appended for this request only as a final system message after the transcript's messages (after the cache breakpoints, which stay on the instructions and the last user message); never stored in the transcript. Blank sends nothing.

### Changed

- The user agent is `OpenRouterForFoundationModels/0.3.0 (Swift)`.

### Tests

- New suite `StepPolicyTests`: each decision field on the decoded body, the context's step index and tool calls across tool rounds and after a new prompt, string metadata on every step of a turn (other values left out), a retry resending the same decision, the instruction staying out of the next request and the transcript, identity equality, and an unchanged body without a policy (pinned bytes, and a `.default` decision sending the same bytes as none).

### Verification

- Offline macOS tests pass: 199 bridge/session tests (13 new; the five live tests skip without `OPENROUTER_API_KEY`) and 40 API tests. The release build passes.
- No device SDK, simulator or credentialed OpenRouter runs were performed for this release.

## 0.2.0 — 2026-10-22

Errors and usage now follow Foundation Models conventions, a model given only by its id works under strict capabilities, tool calls and results always travel in pairs, and requests retry before the first byte, keep sticky routing and prompt caches, send schemas in declared order with their guides, and encode each image once. Hosts can run their sessions against scripted HTTP with no network.

**Breaking change:** capability gates now throw `LanguageModelError.unsupportedCapability` instead of `OpenRouterError.unsupportedCapability` (structured output previously threw `OpenRouterError.unsupportedGenerationGuide`). Code that catches those `OpenRouterError` cases no longer sees them; see Migration below.

### Added

- `OpenRouterErrorMetadata` keys and `LanguageModelError.openRouterError` / `.openRouterStatusCode`: every mapped error keeps the corresponding `OpenRouterError`, status, error code, `Retry-After` seconds and moderation reasons.
- `OpenRouterUsageMetadata`: per-step `cost`, the running `turnCost` over tool rounds, `upstreamCost` (`cost_details.upstream_inference_cost`), `isBYOK`, `cacheWriteTokens`, `model` and `generationID` in usage metadata; `costOfTurn(from:)` and `totalCost(in:)`. Foundation Models sums tokens into `session.usage` but keeps no metadata there, so each step also records its cost on its transcript entry.
- `OpenRouterHTTPTransport` and a `transport:` parameter on every `OpenRouterLanguageModel` initializer; the transport rides in `OpenRouterExecutor.Configuration` as an `OpenRouterTransportHandle` (hashed by identity), so the framework builds the normal executor with it.
- `ScriptedOpenRouterTransport` (`@_spi(Testing)`): scripted replies and recorded requests for host tests without a network.
- `OpenRouterRequestOptions` (`requestOptions:` on every `OpenRouterLanguageModel` initializer and in `OpenRouterExecutor.Configuration`): retries, `session_id`, prompt caching, structured output and image encoding in one value.
- **Retries** (`OpenRouterRetryPolicy`, on by default: two retries, 0.5 s / 1 s with jitter, server waits up to 10 s, 12 s in total): 429 honouring `Retry-After` / `X-RateLimit-Reset`, 408/502/503/504 (HTTP, or in an HTTP 200 stream before any delta) and connections lost before the first byte. Never after the first text/reasoning/tool-call delta, on other 4xx, 500, or cancellation. `OpenRouterUsageMetadata.attempts` / `attempts(from:)` and `OpenRouterErrorMetadata.attempts` report the count.
- **Sticky routing and prompt caching**: `session_id` from `OpenRouterRequestMetadata.sessionID` (per request) or `requestOptions.sessionID`; `OpenRouterPromptCaching.automatic` puts `cache_control` breakpoints on the system prompt and the last user message for `anthropic/`, `google/gemini`, `qwen/` models (configurable prefixes, optional `1h` TTL).
- **Structured output**: `OpenRouterStructuredOutput` names the response format (`.fixed`, `.schemaName`, or `OpenRouterRequestMetadata.responseFormatName` per request) and sets `strict` by policy (`.whenCompatible` default, `.never`).
- **Images**: `OpenRouterImageEncoding` (default long edge 1568 px, JPEG 0.8 for photos and images over 768 px, PNG otherwise; `.original` = full-size PNG); each image is encoded once, cached by a SHA-256 digest of its pixels, orientation and settings.

### Changed

- **Breaking:** errors are Foundation Models errors where the SDK has a case: capability gates throw `LanguageModelError.unsupportedCapability` (was `OpenRouterError.unsupportedCapability`; structured output was `unsupportedGenerationGuide`), `finish_reason: content_filter` and moderation 403s throw `.guardrailViolation`, 408 and timeout codes throw `.timeout`, and 429 throws `.rateLimited` with `resetDate` read from `Retry-After` (seconds or HTTP date) or `X-RateLimit-Reset`. Credentials, credits, other 403/404, 5xx and network failures stay `OpenRouterError`.
- Usage is reported once per step, at its end, on the entry kind of the step. Cost moved into usage metadata.

### Changed (wire)

- Schemas (response format and tool parameters) keep their declared property order: `x-order` is written as the order of `properties` and no longer sent; the request body is otherwise still encoded with sorted keys.
- Generation guides reach the schema: `minimum`, `maximum`, `minItems`, `maxItems`, `pattern` (previously stripped).
- `strict: true` only when strict mode accepts the schema (object root, every property required, no `allOf` / `oneOf`); schemas with optional properties are sent with `strict: false` (previously always `true`).
- Images are scaled and JPEG-encoded by default (previously full-resolution PNG every request).
- Retries are on by default: a scripted test with one retryable failure now makes a second request.

### Fixed

- A model given only by its id (`OpenRouterLanguageModel(name: "vendor/model", …)`, `OpenRouterModel(id:)`, string literals, `.auto`, `.free`) now gets `Capabilities.permissiveUnknown`, so the README quick start no longer throws on reasoning, tools or structured output under `strictCapabilities`. Capabilities passed explicitly, and catalog capabilities, stay authoritative; `resolveIfPresent` still returns `.unknown` for ids the catalog does not know.
- Framework reasoning hints (`.reasoningLevel`) on a model without reasoning are dropped instead of throwing; only a fixed `reasoning:` is enforced.
- Tool calls and tool results are always sent in pairs: a call without a result, a result without its call (for example after the host trims an editable iOS 27 transcript), and repeated ids are dropped before the request is sent. Tool-only assistant messages are sent without `content`.
- Streamed tool calls are announced once their id and name are known, so a late id no longer creates two calls; a call without any id runs under one local id.
- `reasoning_details` fragments are merged by `index` and stored twice per step instead of being re-encoded on every delta.
- A tool step no longer creates an empty response entry in the transcript.

### Migration

- **Capability errors:** where you caught `OpenRouterError.unsupportedCapability` or `.unsupportedGenerationGuide`, catch `LanguageModelError.unsupportedCapability` instead. The original `OpenRouterError` is still available as `error.openRouterError`, and the HTTP status as `error.openRouterStatusCode`.
- **Rate limits, timeouts, moderation:** 429 now arrives as `LanguageModelError.rateLimited` (use its `resetDate`), 408 and timeout codes as `.timeout`, content filters and moderation 403s as `.guardrailViolation`.
- **Cost:** read `OpenRouterUsageMetadata.cost` / `.turnCost` from usage metadata, or `OpenRouterUsageMetadata.totalCost(in:)` over a transcript.
- **Retries:** pass `requestOptions: OpenRouterRequestOptions(retry: .disabled)` to keep exactly one request per call (for example in tests that script a single failing reply).
- **Images:** pass `requestOptions: OpenRouterRequestOptions(images: .original)` to keep sending full-size PNG.
- **Strict schemas:** schemas with optional properties are now sent with `strict: false`; use `OpenRouterStructuredOutput(strictness: .never)` to turn strict mode off everywhere.

### Tests

- New suites `RetryTests`, `PromptCachingTests`, `SchemaFidelityTests`, `ImageEncodingTests` (sessions on scripted transports) and `OrderedSchemaEncodeTests`. `SessionFixture.model` turns retries off so error-mapping suites keep scripting one reply.
- Session suites now run on the public transport hook (no test-only forwarding executor) and assert `tool_call_id` replay, parallel calls, trimmed transcripts, usage and cost over two rounds, merged reasoning replay and error mapping per status. Event translation is asserted by value. Vacuous assertions were replaced. Live tests are disabled, not failed, without `OPENROUTER_API_KEY`.

### Known SDK behaviour

- `LanguageModelError.ContextSizeExceeded.init(…metadata:)` drops its metadata argument on the 27.x SDK; the package assigns the property after construction.

### Verification

- Offline macOS tests pass: 186 bridge/session tests (the five live tests skip without `OPENROUTER_API_KEY`) and 40 API tests.
- iOS, watchOS and visionOS device SDK library builds and the iOS Simulator demo build pass.
- No simulator or signed-device runtime execution and no credentialed OpenRouter calls were performed for this release.

### Not yet supported

- Automatic `provider.require_parameters`; `user`, `parallel_tool_calls` and provider overrides per request; top-level `cache_control`; per-tool `strict`.
- Server tools (`openrouter:web_search`, …) and `url_citation` annotations; the docs still describe the deprecated `web` plugin.
- Image `detail`, URL passthrough and labels.
- Context sizes parsed from error messages; `finish_reason: length` as an error.

## 0.1.2 — 2026-09-19

- Limit published contents to the package, public tests, examples, and contributor documentation.
- Add publication rules, ignore patterns, and automated checks for private files and credential patterns.
- Keep the OS 27 and OpenRouter fixes from 0.1.1; no public API changes.


## 0.1.1 — 2026-09-17

### Package

- Restore compilation against the released Xcode 27 FoundationModels SDK by removing the obsolete transcript segment case.
- Detect top-level HTTP 200 stream failures, numeric/symbolic error codes, legacy choice errors, and error finish reasons. Stop at `[DONE]` and cancel the upstream consumer.
- Preserve ordered signed/encrypted reasoning details through native transcripts, tool continuations, and later turns; avoid duplicated mirrored reasoning text.
- Forward seeded sampling exactly through `Int.max` and reject oversized seeds explicitly.
- Apply all eight image attachment orientations before PNG encoding.

### Demo and documentation

- Isolate keyboard dismissal to the main actor and clarify the Profiles demo's session lifecycle.
- Correct released OS 27 Dynamic Profile examples and document current API coverage and limits.
- Require offline tests and advertised platform/demo builds in CI.

### Verification

- 136 offline macOS tests pass (105 bridge/session, 31 API).
- iOS, watchOS, and visionOS device SDK library builds and the iOS simulator demo build pass.
- The current iOS test bundle builds, but runtime execution was not admitted due to host load. The earlier 112-test iOS pass predates these API fixes.
- Public catalog decoding succeeds for 444 models. No credentialed inference or signed-device validation was performed.

## 0.1.0 — 2026-07-18

### Added

- **OpenRouterDemo** — full-matrix iOS 27 reference app under `Examples/DemoApp`.
- Full docs under `Docs/` — index, GettingStarted, APIReference, Security, Migration, Architecture, Testing, catalog, demo, feature matrix, maintenance.
- Free-model live OpenRouter tests (`LiveOpenRouterTests`; opt-in via `OPENROUTER_API_KEY`; CI uses `--skip LiveOpenRouter`).
- `EndpointPolicy` — shared baseURL + proxy header rules.
- Expanded `OpenRouterError` (`http`, `emptyStream`, `invalidEndpoint`, `notFound`, `permission`).
- Framework unit tests: `RequestBuilder`, `EventTranslator` (via `GenerationEventSink`), `OpenRouterExecutor` mock transport, catalog resolve/TTL, model/UI filters.
- Package-internal `GenerationEventSink` so translator tests avoid channel back-pressure deadlocks.

### Changed

- Internal refactor: `RequestBuilder` split (Segments/Schema), cleaner `EventTranslator` / `ErrorMapper`, shared `HeaderSanitizer` for client + `EndpointPolicy`.
- Empty / malformed SSE maps to `OpenRouterError.emptyStream`.
- RequestBuilder unit tests cover tools history, vision, sampling, toolChoice, structured output.

### Security

- API key auth requires `https://openrouter.ai` host (no custom baseURL with secrets).
- Proxied headers sanitized; cannot override `Authorization` / hop-by-hop fields.
- `AuthMode` fully redacts secrets (no key prefix leak).
- Catalog validates endpoint + uses timeout-configured session; single-flight refresh.
- Demo Keychain secrets; HTTPS proxy policy; legacy UserDefaults token migration.

### Fixed (package)

- `strictCapabilities` now gates **tools** and **vision** (throw or drop).
- All HTTP errors map to public `OpenRouterError` / `LanguageModelError` (no package `APIError` leak).
- `URLError.cancelled` → `CancellationError`.
- Catalog index uses `uniquingKeysWith` (no crash on duplicate ids).
- `resolveIfPresent` only soft-falls back on unknown id (rethrows transport errors).
- SSE empty / too-many-malformed streams throw instead of silent success.

### Fixed (demo)

- Chat stream generation token (Clear/Stop race-safe); cancel shows “(cancelled)”.
- Chat UI coalesces stream updates (~40ms); resolve model before send.
- Catalog search debounced; filter prefers local cache.
- Keychain “unsaved key” hint; bootstrap re-resolves model id.
- Grok/ChatGPT-style rounded composer (not capsule).

### Demo UX (earlier)

- 5 tabs; Labs (tests + docs); dismissible dev-key notice; effort in Chat.
