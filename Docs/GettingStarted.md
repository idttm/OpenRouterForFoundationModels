# Getting started

Use any OpenRouter model through Apple’s Foundation Models `LanguageModelSession` API — streaming, guided generation, and tool calling use the same session surface as on-device models.

> **OS 27.** Targets the released Foundation Models server-side language model APIs on OS 27. Requires Xcode 27. The package remains an early **0.x** release; see [compatibility evidence](./Testing.md) for tested platforms and limits.

## Requirements

| Requirement | Notes |
| --- | --- |
| iOS 27 / macOS 27 / visionOS 27 / watchOS 27 | Package `platforms` in `Package.swift` |
| Xcode 27 | Swift 6.2+ toolchain |
| OpenRouter API key | Development only; use a proxy in production — see [SECURITY.md](./SECURITY.md) |

## Installation

Add the package dependency:

```swift
// Package.swift
dependencies: [
  .package(
    url: "https://github.com/idttm/OpenRouterForFoundationModels.git",
    from: "0.4.0"
  )
]
```

Link the product to your target:

```swift
.target(
  name: "MyApp",
  dependencies: ["OpenRouterForFoundationModels"]
)
```

In app or library code:

```swift
import FoundationModels
import OpenRouterForFoundationModels
```

## API key from the environment

For CLI tools and local experiments, read the key from the environment. Never commit keys to source control.

```swift
let key = ProcessInfo.processInfo.environment["OPENROUTER_API_KEY"] ?? ""
```

```sh
export OPENROUTER_API_KEY=sk-or-…
```

Placeholder form: `sk-or-…`. Real keys belong only in Keychain, secret managers, or CI secrets.

## First session (paid or known id)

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

Streaming uses the same model value:

```swift
for try await partial in session.streamResponse(to: "Hello") {
  print(partial.content, terminator: "")
}
```

## Free models (recommended path)

Hand-typing an id such as `google/gemma-4-26b-a4b-it:free` does **not** tell you whether tools, reasoning, or vision work. Resolve against the live catalog first.

### 1. Refresh the catalog

```swift
let catalog = try OpenRouterModelCatalog(auth: .apiKey(key))
try await catalog.refresh()
```

### 2. Filter by use case

```swift
let freeChat      = await catalog.models(for: .freeChat)       // all free
let freeAgents    = await catalog.models(for: .freeAgent)      // free + tools
let freeReasoning = await catalog.models(for: .freeReasoning)  // free + reasoning
let freeVision    = await catalog.models(for: .freeMultimodal) // free + image/video/audio
```

Or compose a filter:

```swift
let freeJSON = await catalog.models(
  matching: ModelFilter(freeOnly: true, requiresGuidedGeneration: true)
)
```

A model is treated as free when any of:

1. Id ends with `:free`
2. Id is `openrouter/free`
3. Prompt and completion prices are both present and zero

### 3. Drive UI from catalog truth

```swift
let chosen = freeAgents[index]
let ui = chosen.uiConfiguration

// Settings sheet
if ui.showReasoningControls {
  // Picker: ui.effortOptions, default ui.defaultEffort
}
// Badges: ui.featureLabels  // e.g. ["Tools", "Reasoning"]
// Disable tool UI when !ui.supportsTools
```

### 4. Build the language model

```swift
let sessionModel = OpenRouterLanguageModel(
  catalogModel: chosen,
  auth: .apiKey(key),
  applySuggestedReasoning: true
)
let session = LanguageModelSession(model: sessionModel)
```

### Hand-typed free id

```swift
// Throws if the id is not in the catalog after refresh
let resolved = try await catalog.resolve(id: "google/gemma-4-26b-a4b-it:free")

// Soft on unknown id only — returns capabilities.unknown; rethrows transport errors
let soft = try await catalog.resolveIfPresent(id: typedByUser)

let model = OpenRouterLanguageModel(catalogModel: resolved, auth: .apiKey(key))
```

Raw `OpenRouterLanguageModel(name: "…:free", …)` works: an id-only model sends tools, reasoning and schemas and OpenRouter decides. Resolve when the UI must be honest about capabilities. Prefer catalog-backed construction for free models. Details: [CatalogAndFreeModels.md](./CatalogAndFreeModels.md).

## Authentication modes

| Mode | Use when |
| --- | --- |
| `.apiKey("sk-or-…")` | Local development and CLI |
| `.proxied(headers:)` | Production — your relay holds the OpenRouter key |

### Development (API key)

```swift
let auth: AuthMode = .apiKey(key)
// baseURL must stay on openrouter.ai (enforced by EndpointPolicy)
```

### Production (proxy)

```swift
let auth: AuthMode = .proxied(headers: [
  "X-App-Token": appSessionToken
])

let model = OpenRouterLanguageModel(
  name: "openrouter/auto",
  auth: auth,
  baseURL: URL(string: "https://api.yourapp.com/openrouter")!
)
```

Your server receives the request, attaches `Authorization: Bearer sk-or-…`, and forwards to OpenRouter. The shipping app never embeds the OpenRouter key.

Full rules: [SECURITY.md](./SECURITY.md).

## Reasoning effort

```swift
// Fixed on the model value — wins over framework per-request hints
OpenRouterLanguageModel(name: id, auth: auth, reasoning: .effort(.xhigh))
OpenRouterLanguageModel(name: id, auth: auth, reasoning: .maxTokens(8000))
OpenRouterLanguageModel(name: id, auth: auth, reasoning: .disabled)
```

Effort is clamped to each model’s `reasoning.supportedEfforts` from the catalog when available. Models that hide chain-of-thought may still accept effort while returning little or no visible reasoning text.

## App attribution (optional)

OpenRouter rankings use optional headers:

```swift
OpenRouterLanguageModel(
  name: id,
  auth: auth,
  appAttribution: AppAttribution(
    referer: "https://github.com/YOUR_ORG/YourApp",
    title: "YourApp"
  )
)
```

## Example CLI

```sh
OPENROUTER_API_KEY=sk-or-… swift run OpenRouterExample --list
OPENROUTER_API_KEY=sk-or-… swift run OpenRouterExample --list --free
OPENROUTER_API_KEY=sk-or-… swift run OpenRouterExample --list --use-case agent
OPENROUTER_API_KEY=sk-or-… swift run OpenRouterExample --inspect --model google/gemma-4-26b-a4b-it:free
OPENROUTER_API_KEY=sk-or-… swift run OpenRouterExample --model google/gemma-4-26b-a4b-it:free --effort high "Hello"
```

## iOS demo

```sh
open Examples/DemoApp/OpenRouterDemo.xcodeproj
# Run on an iOS 27 simulator or device. Save the key under Settings (Keychain).
```

See [DemoApp.md](./DemoApp.md).

## Next steps

| Topic | Guide |
| --- | --- |
| Public API surface | [APIReference.md](./APIReference.md) |
| Request pipeline | [Architecture.md](./Architecture.md) |
| Dynamic Profiles | [DynamicProfiles.md](./DynamicProfiles.md) |
| Tests | [Testing.md](./Testing.md) |
| Capability / free-model migration notes | [Migration.md](./Migration.md) |
