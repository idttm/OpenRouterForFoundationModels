# Architecture

OpenRouterForFoundationModels bridges [OpenRouter](https://openrouter.ai) to Apple’s [Foundation Models](https://developer.apple.com/documentation/foundationmodels) `LanguageModel` / `LanguageModelExecutor` protocols.

> **OS 27.** Targets the released Foundation Models server-side provider APIs on OS 27. Requires Xcode 27. The package remains an early **0.x** release; internal pipeline types may still evolve. See [compatibility evidence](./Testing.md).

## Modules

```text
App / LanguageModelSession
        │
        ▼
OpenRouterForFoundationModels     (public product)
  · OpenRouterLanguageModel       LanguageModel entry
  · OpenRouterExecutor            HTTP generation + streaming
  · OpenRouterModelCatalog        live model list + free filters
  · RequestBuilder / EventTranslator / ReasoningPolicy
  · EndpointPolicy / ErrorMapper
        │
        ▼
OpenRouterAPI                     (public product too; re-exported)
  · OpenRouterClient              chat/completions + /models, retries, send-it-yourself
  · OpenRouterChatRequest / OpenRouterChatResponse / OpenRouterAPIError
  · AuthMode / EndpointRule / OpenRouterHTTPTransport / OpenRouterRetryPolicy
  · SSEParser / StreamChunk       (package level: the session's stream)
```

| Target | FoundationModels? | Role |
| --- | --- | --- |
| `OpenRouterAPI` | No | Public Chat Completions client and wire types, auth modes, endpoint rule, transport, retry policy; SSE (package level) |
| `OpenRouterForFoundationModels` | Yes | Protocol conformance, catalog UX types, error mapping |
| `OpenRouterExample` | Yes | CLI (`--list`, `--free`, `--inspect`, chat) |
| `Examples/DemoApp` | Yes | OpenRouterDemo iOS 27 reference app |

Apps import **`OpenRouterForFoundationModels`**, which re-exports `OpenRouterAPI`. An app that needs only the client (one request in, one decoded response out, no session) can depend on the **`OpenRouterAPI`** product alone.

### One client under both paths

The session path and a host's own calls share one `OpenRouterClient`, one `AuthMode`, one endpoint rule (`EndpointRule`, which `EndpointPolicy` wraps for the session's errors), one header filter (`HeaderSanitizer`), one transport protocol and one retry rule (`OpenRouterRetryPolicy`). The session streams (`stream`, package level) and retries only before any delta reached the session; the client's `send` is non-streamed, retries only when the host sets a policy, and bounds the call with a `deadline`. Both encode `OpenRouterChatRequest` with the same encoder (sorted keys, schemas in their declared property order), so the session path's request bytes are what they were in 0.3.

---

## Request pipeline

Generation always flows through one path:

```text
LanguageModelSession
        │  respond / streamResponse
        ▼
OpenRouterExecutor.respond(to:streamingInto:)
        │
        ├─ EndpointPolicy.validateBaseURL
        │
        ├─ RequestBuilder.build
        │     transcript → messages
        │     tools / vision gates (strictCapabilities)
        │     ReasoningPolicy → wire reasoning
        │     provider, models fallbacks, plugins, response_format
        │
        ├─ OpenRouterClient.stream  (POST SSE /api/v1/chat/completions)
        │
        ├─ EventTranslator.translate
        │     StreamChunk → GenerationEventSink / channel
        │
        └─ ErrorMapper.map  (APIError / URLError → public errors)
```

### Step-by-step

1. **Session** calls `OpenRouterExecutor.respond(to:streamingInto:)` with a generation request (transcript, tools, schema, options).
2. **EndpointPolicy** re-validates `baseURL` for the current `AuthMode` (apiKey only on openrouter.ai; proxy HTTPS / loopback).
3. **RequestBuilder** maps Foundation Models transcript entries to OpenRouter chat messages:
   - instructions → system message  
   - prompts → user (text / image parts)  
   - responses → assistant  
   - reasoning → assistant `reasoning` field when replaying  
   - tool calls / tool outputs → OpenAI-style tool messages (`Transcript.ToolCall.id` is the `tool_call_id`; the framework returns it as `ToolOutput.id`)  
   - **pairing repair**: every assistant `tool_calls` entry must be answered by a `tool` message with the same id directly after it. A call without a result (e.g. the host trimmed the transcript) is dropped, an assistant left with no calls and no text is dropped, and a result whose call is not in the assistant message just before it is dropped. A tool-only assistant message is sent without `content`.  
4. **Capability gates** (`strictCapabilities`, default `true`) on the model's *declared* capabilities (id-only models allow everything):
   - Tools without `toolCalling` → throw `LanguageModelError.unsupportedCapability(.toolCalling)` (or drop if non-strict)  
   - Images without `vision` → throw `.unsupportedCapability(.vision)` (or strip if non-strict)  
   - Schema without `guidedGeneration` → throw `.unsupportedCapability(.guidedGeneration)` (or omit if non-strict)  
5. **ReasoningPolicy** resolves fixed model reasoning, framework hints, and catalog support into the wire `reasoning` object.
6. **OpenRouterClient** POSTs SSE to `/api/v1/chat/completions` with auth headers (Bearer for apiKey via client config; sanitized proxy headers for `.proxied`).
7. **EventTranslator** turns OpenAI-style deltas into channel events (order below).
8. **ErrorMapper** maps failures to `OpenRouterError`, `LanguageModelError`, or `CancellationError`. Package-internal `APIError` never surfaces to apps.

### EventTranslator order

1. Reasoning / text / tool-call deltas as they arrive. A tool call is announced once its id **and** name are known; earlier argument fragments are buffered, so the framework sees one call per provider call. A call whose id never arrives runs under a local `call_<index>_<random>` id.  
2. `reasoning_details`: stored when the first block arrives (so the reasoning entry precedes the answer) and once more at the end, merged by `index` (`text`, `summary`, `data`, `signature` concatenated). Linear work, not a re-encode per delta.  
3. At the end of the step: entry metadata (model, generation id, cost, BYOK) and usage (tokens + cost, turn total, upstream cost, cache writes). A tool step reports on the tool-calls entry and creates no empty response entry; a text step reports on the response entry.  

Foundation Models keeps only the last `updateUsage` of a step and sums token counts across steps into `session.usage`; it does not carry usage metadata into `session.usage`, and `response.usage` is the last step's usage. The turn total therefore comes from the transcript: each step's cost is recorded on its entry, and the executor adds the cost of the steps after the last prompt (`OpenRouterUsageMetadata`).

Empty streams and excessively malformed SSE fail instead of completing as silent success (`OpenRouterError.emptyStream` or mapped upstream errors).

Unit tests use an internal `GenerationEventSink` / recording actor because the live generation channel back-pressures until a consumer reads.

---

## Catalog

`OpenRouterModelCatalog` is an **actor** independent of any session. Refresh once (or on TTL expiry), then build many `OpenRouterLanguageModel` values.

| Concern | Behavior |
| --- | --- |
| Source | `GET /api/v1/models` via `OpenRouterClient` |
| Cache TTL | Default 3600s; `refresh(force: true)` bypasses |
| Single-flight | Concurrent `refresh` callers share one network task |
| Index | `uniquingKeysWith` on duplicate ids (last wins) |
| Auth | Same `AuthMode` / proxy headers as chat |
| Endpoint | Validated with `EndpointPolicy` at init |

### Model identity

| Construction | Capabilities |
| --- | --- |
| Hand-typed id / string literal / `.auto` / `.free` | `capabilities == .permissiveUnknown` — everything is sent, OpenRouter decides |
| Explicit `capabilities:` | Authoritative for the strict gates |
| Catalog descriptor | Derived from `supported_parameters` + modalities + reasoning info |
| `resolve` | Catalog-backed or throw |
| `resolveIfPresent` | Catalog-backed, or soft unknown **only** for missing id; transport errors rethrow |

### Free detection

A model is free when any of:

1. Id ends with `:free`  
2. Id is `openrouter/free`  
3. Prompt and completion prices are both present and zero  

### Filters and UI

- **Use cases:** `ModelUseCase.freeChat | freeAgent | freeReasoning | freeMultimodal | freeStructured | freeFiles | custom`  
- **Filters:** `ModelFilter` composition (`freeOnly`, tools, vision, price caps, …)  
- **UI:** `OpenRouterModel.uiConfiguration` → effort pickers, feature badges, tool toggles  

Prefer `catalog.resolve(id:)` (or filters) before session construction so tool/reasoning claims are honest. Deep dive: [CatalogAndFreeModels.md](./CatalogAndFreeModels.md).

---

## Reasoning policy

Internal `ReasoningPolicy` produces the OpenRouter `reasoning` JSON field.

### Precedence

```text
1. Fixed OpenRouterReasoning on OpenRouterLanguageModel  (always wins when set)
2. Framework per-request hints (thinking effort / context options)
3. Catalog defaults (mandatory / defaultEnabled / defaultEffort)
```

### Behaviors

| Situation | Strict | Non-strict |
| --- | --- | --- |
| Model does not advertise reasoning | Throw `LanguageModelError.unsupportedCapability(.reasoning)` for a fixed `reasoning:`; framework hints are omitted | Omit reasoning |
| Effort not in `supportedEfforts` | Clamp; throw if forced and no clamp match | Clamp / pass-through |
| Disable when `mandatory` | Throw if forced disable | Fall back to default effort |
| `maxTokens` budget | Sent when requested | Same |

`OpenRouterReasoning.Effort` values: `max`, `xhigh`, `high`, `medium`, `low`, `minimal`, `none`.

Clamp prefers the closest lower-or-equal effort on OpenRouter’s highest-first list, then higher.

Fixed reasoning is part of `OpenRouterExecutor.Configuration`’s hash — changing effort creates a new executor instance (expected).

---

## Auth

| Mode | When |
| --- | --- |
| `.apiKey` | Development only (key is extractable from a shipping binary) |
| `.proxied(headers:)` | Production; app hits your relay; relay adds OpenRouter key |

Optional `AppAttribution` sets `HTTP-Referer` / `X-OpenRouter-Title`.

**Catalog, executor and `OpenRouterClient`** all honor `.proxied` headers on every request (`/models` and `/chat/completions`) under one endpoint rule.  
`AuthMode`’s `description` / `debugDescription` **redact** secrets — safe for logs; equality still compares full material for executor caching.

Full rules: [SECURITY.md](./SECURITY.md).

---

## Executor caching

`OpenRouterExecutor.Configuration` is `Hashable`. The framework reuses one executor per unique configuration:

- model id and catalog metadata identity  
- auth mode (full credential material)  
- fixed reasoning, provider prefs, plugins  
- base URL, timeout, `strictCapabilities`  

Profile switches that change any of these fields create a new executor. That is expected.

---

## Error mapping

```text
CancellationError          → pass through
OpenRouterError            → pass through
APIError (internal)        → OpenRouterError / LanguageModelError
URLError.timedOut          → LanguageModelError.timeout
URLError.cancelled         → CancellationError
other                      → OpenRouterError.upstream (sanitized)
```

Rate limits and context overflows map to Foundation Models error cases. Messages pass through `OpenRouterError.sanitize` to strip key-shaped substrings.

---

## Dynamic Profiles

Profiles are an **Apple session** feature. This package only supplies `LanguageModel` values. OpenRouter plugins, fallbacks, and fixed reasoning live on each `OpenRouterLanguageModel` instance, not on the Apple Profile object.

See [DynamicProfiles.md](./DynamicProfiles.md).

---

## Related docs

- [GettingStarted.md](./GettingStarted.md)
- [APIReference.md](./APIReference.md)
- [SECURITY.md](./SECURITY.md)
- [CatalogAndFreeModels.md](./CatalogAndFreeModels.md)
- [Testing.md](./Testing.md)
- [DynamicProfiles.md](./DynamicProfiles.md)
- [DemoApp.md](./DemoApp.md)
- [FeatureMatrix.md](./FeatureMatrix.md)
- [Migration.md](./Migration.md)
- [Maintenance.md](./MAINTENANCE.md)
- Docs index: [README.md](./README.md)
- Root [README](../README.md)
