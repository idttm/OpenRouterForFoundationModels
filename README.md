# OpenRouter for Foundation Models

[![License](https://img.shields.io/badge/license-Apache%202.0-blue.svg)](LICENSE)
[![Platforms](https://img.shields.io/badge/platforms-iOS%20%7C%20macOS%20%7C%20visionOS%20%7C%20watchOS%2027-lightgrey.svg)](Package.swift)
[![Swift](https://img.shields.io/badge/Swift-6.2+-orange.svg)](Package.swift)

Use **any OpenRouter model** as a server-side language model through Apple’s [Foundation Models](https://developer.apple.com/documentation/foundationmodels) framework.

The package conforms OpenRouter to the framework’s `LanguageModel` protocol, so you drive it with the same `LanguageModelSession` API you use for Apple’s on-device model — `respond(to:)`, streaming, guided generation, and tool calling work the same way.

Unlike a single-provider bridge, OpenRouter is a **router**: pick any model id, load a live catalog for in-app pickers, set provider preferences, model fallbacks, and reasoning effort.

> **Beta.** Targets the Foundation Models server-side language model API in the **OS 27** betas (iOS / macOS / visionOS / watchOS **27**). Requires **Xcode 27**. APIs may change before general availability.

## Requirements

- iOS 27 / macOS 27 / visionOS 27 / watchOS 27 (beta)
- Xcode 27 (beta)
- An [OpenRouter](https://openrouter.ai) API key for development (use a proxy in production)

## Installation

```swift
dependencies: [
  .package(url: "https://github.com/idttm/OpenRouterForFoundationModels.git", from: "0.1.0")
]
```

```swift
import FoundationModels
import OpenRouterForFoundationModels
```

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

Full walkthrough (free models, auth modes, env key): **[Docs/GettingStarted.md](Docs/GettingStarted.md)**.  
Documentation index: **[Docs/README.md](Docs/README.md)**.

## Free models, pickers, and dynamic config

Hand-typing a free id like `tencent/hy3:free` does **not** tell you whether tools or reasoning work. The catalog does.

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
let resolved = try await catalog.resolve(id: "tencent/hy3:free")
// Soft: unknown id → conservative capabilities (tools/reasoning off until known)
// Transport / auth failures still throw
let soft = try await catalog.resolveIfPresent(id: typedByUser)

let model = OpenRouterLanguageModel(catalogModel: resolved, auth: .apiKey(key))
```

Raw `OpenRouterLanguageModel(name: "…:free", …)` still works, but capabilities stay **unknown** until you resolve — safer than inventing tool support. By default, `strictCapabilities` is **true** and unsupported tools/vision/guided output throw early instead of failing as opaque upstream errors.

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

### Example: on-device + free agent + paid reasoning

> **Beta note.** Profile DSL names may shift slightly across Xcode 27 betas (`Profile` / `DynamicProfile` / session initializers). The shape below matches the public framework surface: profiles carry model + instructions + tools + modifiers; the session owns the shared transcript.

```swift
import FoundationModels
import OpenRouterForFoundationModels

struct AssistantProfiles: LanguageModelSession.DynamicProfile {
  let local: SystemLanguageModel
  let freeAgent: OpenRouterLanguageModel
  let paidDeep: OpenRouterLanguageModel
  let searchTool: any Tool   // your client-side Tool

  var body: some LanguageModelSession.DynamicProfile {
    // Cheap / private — short classification, local formatting
    LanguageModelSession.Profile {
      """
      You are a fast local assistant. Keep answers short.
      """
    }
    .model(local)

    // Free OpenRouter — only attach tools if catalog said tools work
    LanguageModelSession.Profile {
      """
      You are an agent that may call tools. Prefer free-tier models.
      """
    }
    .model(freeAgent)
    .toolCallingMode(.allowed)
    // .thinkingEffort(...) only if freeAgent.uiConfiguration.showReasoningControls

    // Paid OpenRouter — deeper reasoning for hard turns
    LanguageModelSession.Profile {
      """
      You are a careful analyst. Prefer accuracy over speed.
      """
    }
    .model(paidDeep)
    .thinkingEffort(/* map from ContextOptions / UI */)
    .toolCallingMode(.allowed)
  }
}

func makeSession(auth: AuthMode) async throws -> LanguageModelSession {
  let catalog = try OpenRouterModelCatalog(auth: auth)
  try await catalog.refresh()

  // Prefer catalog-backed free models with tools
  let freeAgents = await catalog.models(for: .freeAgent)
  let freePick =
    freeAgents.first
    ?? (try await catalog.resolve(id: "tencent/hy3:free"))
  let freeUI = freePick.uiConfiguration
  precondition(freeUI.supportsTools, "Pick a free model that advertises tools")

  let freeAgent = OpenRouterLanguageModel(
    catalogModel: freePick,
    auth: auth,
    applySuggestedReasoning: true
  )

  // Paid model — high effort fixed on the model value (also wins over per-request hints)
  let paidDeep = OpenRouterLanguageModel(
    name: "anthropic/claude-sonnet-5",
    auth: auth,
    reasoning: .effort(.high),
    provider: .init(requireParameters: true, sort: .throughput)
  )

  let profiles = AssistantProfiles(
    local: SystemLanguageModel(),
    freeAgent: freeAgent,
    paidDeep: paidDeep,
    searchTool: /* your Tool */
  )

  // Session initializer for profiles (beta: see LanguageModelSession docs)
  return LanguageModelSession(profiles)
}
```

Routing idea inside the product:

| User intent | Profile | Why |
| --- | --- | --- |
| Tag / short rewrite / offline | `local` | Free, private, no network |
| Tool-using agent on a budget | `free-agent` | Catalog-filtered free + tools |
| Hard reasoning / long context | `deep-paid` | Paid OpenRouter + high effort |

```swift
// Pseudocode — activate whichever profile the product needs for this turn
// (exact activation API is on LanguageModelSession / DynamicProfile in the beta SDK)
// session.activate("free-agent")
let reply = try await session.respond(to: userPrompt)
```

### What works well

| Concern | Behavior |
| --- | --- |
| OpenRouter in a Profile | Yes — `OpenRouterLanguageModel` is a `LanguageModel` |
| Free catalog + Profiles | Use `uiConfiguration` so a free profile never enables tools/reasoning “blindly” |
| Mid-session model switch | Transcript stays on the session; each turn uses the active profile’s model |
| Reasoning effort | Profile `.thinkingEffort` / framework hints → our reasoning policy; **fixed** `reasoning:` on `OpenRouterLanguageModel` still wins when set |
| Client tools | Session/profile tools (device) |
| OpenRouter plugins (`web`, `file-parser`) | Configured on **each** `OpenRouterLanguageModel` instance, not on the Apple Profile |

### Caveats

1. **Cross-provider transcript** — Switching local ↔ OpenRouter (or free ↔ paid) keeps one transcript, but reasoning blobs and tool formats may not replay perfectly across providers. Prefer related models for multi-step tool turns, or keep agent turns on one backend.
2. **One model value per profile config** — Different plugins / fallbacks / fixed effort ⇒ different `OpenRouterLanguageModel` instances.
3. **Executor cache** — Our executor is keyed by `Configuration` (model id, auth, reasoning, provider, …). Profile switches to a new config create a new executor; that is expected.
4. **Skills** — Apple’s higher-level Skills package builds on Dynamic Profiles. This package does not implement Skills; pass OpenRouter models into any Skill/Profile that takes `LanguageModel`.
5. **Beta churn** — Re-check `LanguageModelSession.Profile` / `DynamicProfile` docs when you upgrade Xcode 27 betas.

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
OPENROUTER_API_KEY=sk-or-… swift run OpenRouterExample --inspect --model tencent/hy3:free
OPENROUTER_API_KEY=sk-or-… swift run OpenRouterExample --model tencent/hy3:free --effort high "Hello"
```

## iOS demo (OpenRouterDemo)

Full-matrix **iOS 27** reference app — catalog pickers, streaming chat, client tools, guided generation, Dynamic Profiles, plugins, provider prefs.

```sh
open Examples/DemoApp/OpenRouterDemo.xcodeproj
# Run on an iOS 27 simulator/device. Save your OpenRouter key in Settings (Keychain).
```

See [Examples/DemoApp/README.md](Examples/DemoApp/README.md) and [Docs/DemoApp.md](Docs/DemoApp.md).  
When the package or Foundation Models beta changes, follow [Docs/MAINTENANCE.md](Docs/MAINTENANCE.md) so demo + docs stay aligned ([Docs/FeatureMatrix.md](Docs/FeatureMatrix.md)).

## Package layout

| Target | Role |
| --- | --- |
| `OpenRouterAPI` | HTTP client, SSE, request/response types, models catalog DTO |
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
| [Docs/MAINTENANCE.md](Docs/MAINTENANCE.md) | Keep package, demo, and docs in sync |
| [Docs/Publishing.md](Docs/Publishing.md) | Maintainer release checklist |

Also: [CONTRIBUTING.md](CONTRIBUTING.md) · [SECURITY.md](SECURITY.md) (vulnerability reporting)

## Testing

Requires Xcode 27 and a macOS 27 host.

```sh
swift build
swift test --skip LiveOpenRouter
```

See [Docs/Testing.md](Docs/Testing.md) for platform builds and optional live tests.

## Privacy

Traffic leaves the device. Prefer `provider: .init(zdr: true, dataCollection: .deny)` when your product requires stricter routing. Document cloud processing to users.

## Security

See [SECURITY.md](SECURITY.md) for how to report vulnerabilities. Operational security (auth modes, endpoint policy, proxy vs API key): [Docs/SECURITY.md](Docs/SECURITY.md).

## License

Apache-2.0
