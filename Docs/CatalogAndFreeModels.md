# Catalog & free models

## Why resolve?

Typing `google/gemma-4-26b-a4b-it:free` does not tell the app whether the model supports tools, reasoning, or vision. OpenRouter’s `GET /api/v1/models` does.

```swift
let catalog = OpenRouterModelCatalog(auth: .apiKey(key))
try await catalog.refresh()

let freeAgents = await catalog.models(for: .freeAgent)
let resolved = try await catalog.resolve(id: "google/gemma-4-26b-a4b-it:free")
let ui = resolved.uiConfiguration
```

## Free detection

A model is free when any of:

1. `id` ends with `:free`
2. `id == openrouter/free`
3. Prompt and completion prices are both present and `0`

## Use-case presets

| `ModelUseCase` | Filter meaning |
| --- | --- |
| `.freeChat` | All free models |
| `.freeAgent` | Free + tools |
| `.freeReasoning` | Free + reasoning |
| `.freeMultimodal` | Free + image/video/audio |
| `.freeStructured` | Free + guided / structured JSON |
| `.freeFiles` | Free + native `file` modality |
| `.custom(ModelFilter)` | Arbitrary composition |

## Dynamic UI config

`ModelUIConfiguration` exposes:

- `isFree`, `featureLabels`, `available` / `unavailable` features
- Reasoning: `showReasoningControls`, `effortOptions`, `defaultEffort`, `suggestedReasoning`
- Booleans: tools, vision, video, audio, file input, structured output

Use it to build pickers and to avoid enabling tools on models that do not advertise them.

## Files vs plugins

| Signal | Meaning |
| --- | --- |
| `supportsFileInput` | Model architecture includes `file` modality |
| `OpenRouterPlugin.fileParser` | Server-side OpenRouter plugin (works even for text-only models) |

## Manual id paths

```swift
// Hard fail if unknown
let m = try await catalog.resolve(id: typed)

// Soft for unknown id only → capabilities.unknown (tools/reasoning off).
// Transport / auth failures still throw.
let m = try await catalog.resolveIfPresent(id: typed)

// Raw (not recommended for free models)
OpenRouterLanguageModel(name: "org/x:free", auth: auth)
```

See also [Migration.md](./Migration.md) for strict capabilities and resolve behavior.

## Session construction

```swift
let lm = OpenRouterLanguageModel(
  catalogModel: resolved,
  auth: auth,
  applySuggestedReasoning: true
)
let session = LanguageModelSession(model: lm)
```
