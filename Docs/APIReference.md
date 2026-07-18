# API reference

Public surface of **OpenRouterForFoundationModels**, derived from package sources. Import once:

```swift
import OpenRouterForFoundationModels
// FoundationModels types (LanguageModelSession, Tool, @Generable, …) via:
import FoundationModels
```

`@_exported import OpenRouterAPI` re-exports transport-facing types used in the public bridge (`ProviderPreferences`, `OpenRouterPlugin`, `JSONValue`, and related Codable models).

> **Beta / OS 27.** Protocol members on `LanguageModel` / `LanguageModelExecutor` follow Apple’s OS 27 betas and may rename between toolchains.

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
| `strictCapabilities` | Default `true` — unsupported tools/vision/guided/reasoning throw |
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
  timeout: TimeInterval = 120
)

// Raw id string → capabilities default to .unknown
init(name: String, auth: AuthMode, …)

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
| `Configuration` | `Hashable` key: model, baseURL, auth, fallbacks, provider, reasoning, plugins, attribution, strict, timeout |
| `init(configuration:)` | Validates endpoint policy; builds URLSession client |
| `prewarm(model:transcript:)` | No-op |
| `respond(to:model:streamingInto:)` | Build → stream SSE → channel events |

Apps normally never construct the executor directly; the framework creates one per unique `Configuration`.

---

## Auth & endpoints

### `AuthMode`

```swift
public enum AuthMode: Hashable, Sendable {
  case apiKey(String)
  case proxied(headers: [String: String])
}
```

| Member | Description |
| --- | --- |
| `embedsClientSecret` | `true` when a non-empty API key is embedded |
| `sanitizedProxyHeaders` | Headers after `EndpointPolicy.sanitizeProxyHeaders` (empty for apiKey) |
| `description` / `debugDescription` | Fully redacted secrets (`<redacted N chars>`) |

Equality compares full credential material (required for executor caching). Logging uses redacted descriptions only.

### `EndpointPolicy`

Shared baseURL and proxy-header rules.

| Member | Description |
| --- | --- |
| `trustedAPIKeyHosts` | `openrouter.ai`, `www.openrouter.ai` |
| `protectedHeaderNames` | `authorization`, hop-by-hop, cookie, content-length, … |
| `validateBaseURL(_:for:)` | Throws `OpenRouterError.invalidEndpoint` when disallowed |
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

**Capabilities**

```swift
OpenRouterModel.Capabilities(
  toolCalling, guidedGeneration, vision, video, audio,
  fileInput, samplingParams, reasoning
)
// .unknown — all false (safe hand-typed default)
// .permissiveUnknown — optimistic when you intentionally skip catalog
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

### `OpenRouterModelCatalog` (actor)

| Member | Description |
| --- | --- |
| `defaultBaseURL` | `https://openrouter.ai/api/v1` |
| `defaultCacheTTL` | `3600` seconds |
| `init(auth:baseURL:cacheTTL:appAttribution:)` | Throws if endpoint policy fails |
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
| `.unsupportedCapability(String)` | Tools, vision, reasoning, etc. blocked |
| `.invalidEndpoint(String)` | baseURL / auth policy violation |
| `.http(status:message:)` | HTTP failure (sanitized message) |
| `.emptyStream` | SSE finished with no usable content |
| `.notFound(message:)` | 404 |
| `.permission(message:)` | 403 |
| `.upstream(message:)` | Generic upstream / transport |

`OpenRouterError.sanitize(_:)` redacts credential-shaped substrings (`sk-or-…`, Bearer tokens, etc.).

`ErrorMapper` (internal) also maps:

| Source | Public error |
| --- | --- |
| Rate limit | `LanguageModelError.rateLimited` |
| Context length | `LanguageModelError.contextSizeExceeded` |
| `URLError.timedOut` | `LanguageModelError.timeout` |
| `URLError.cancelled` | `CancellationError` |
| Unsupported guided schema under strict | `LanguageModelError.unsupportedGenerationGuide` |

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
| `RequestBuilder` | Transcript → `ChatCompletionRequest` |
| `EventTranslator` | SSE `StreamChunk` → generation channel events |
| `ReasoningPolicy` | Fixed / framework / catalog → wire `reasoning` |
| `ErrorMapper` | `APIError` / `URLError` → public errors |
| `GenerationEventSink` | Test-friendly channel abstraction |

See [Architecture.md](./Architecture.md).

---

## Session usage (Apple API)

This package does not wrap session construction. Typical patterns:

```swift
let session = LanguageModelSession(model: openRouterModel)
let session = LanguageModelSession(model: openRouterModel, tools: tools, instructions: "…")
// Dynamic Profiles: LanguageModelSession.Profile { … }.model(openRouterModel)
```

Exact Profile / DynamicProfile DSL names track the OS 27 beta SDK.

---

## Related docs

- [GettingStarted.md](./GettingStarted.md)
- [SECURITY.md](./SECURITY.md)
- [CatalogAndFreeModels.md](./CatalogAndFreeModels.md)
- [Migration.md](./Migration.md)
