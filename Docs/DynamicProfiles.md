# Dynamic Profiles + OpenRouter

Apple’s **Dynamic Profiles** (Foundation Models, OS 27) swap model, tools, instructions, and generation modifiers **inside one session** without restarting the conversation. This package supplies `OpenRouterLanguageModel` (`LanguageModel`). Dynamic Profiles and session lifecycle are provided by Apple’s released Foundation Models framework in OS 27 (Xcode 27). The package remains an early **0.x** release; see [Testing.md](./Testing.md) for verification results and limits.

Full product-oriented write-up lives in the root [README](../README.md#dynamic-profiles-apple). Docs index: [README.md](./README.md).

## Mental model

| Layer | Owner | Responsibility |
| --- | --- | --- |
| `LanguageModelSession` | Apple | Transcript, profile activation, client tools |
| `Profile` / `DynamicProfile` | Apple | Per-agent model + instructions + modifiers |
| `OpenRouterLanguageModel` | This package | Wire HTTP, routing, free catalog, reasoning, plugins |
| `OpenRouterModelCatalog` | This package | Free filters, resolve id → capabilities / UI config |

## Stable SDK rules (OS 27 released)

The released OS 27 SDK uses the following API:

- **One active branch**: The `DynamicProfile` `body` property must evaluate to exactly **one active profile**. Use `if`/`else` to choose between profiles.
- **Session initialization**: Construct sessions using `LanguageModelSession(profile:)`.
- **Property-based activation**: Profile switching is driven by `SessionPropertyValues` (accessed via `@SessionProperty` in profiles and mutated via `session.properties`).
- **Reasoning modifier**: Set reasoning effort using `.reasoningLevel(.deep)` (or other framework levels), **not** the legacy `.thinkingEffort`. The underlying model must support reasoning, and an explicit `reasoning:` configuration on `OpenRouterLanguageModel` takes precedence over profile hints.
- **Retained session pattern**: Keep a single `LanguageModelSession` instance alive across turns to preserve transcript history across profile switches.

> [!NOTE]
> **Demo App Behavior:** The demo app's `ProfilesView` (`Examples/DemoApp/OpenRouterDemo/Features/Profiles/ProfilesView.swift`) demonstrates profile construction and `SessionPropertyKey` binding, but currently creates a fresh `LanguageModelSession` per request for isolated smoke checks. As a result, it does **not** demonstrate retained chat history in the UI. For continuous conversations that retain transcript history across profile switches, retain the session instance across turns as shown below.

## Exact stable API sequence

### 1. Define the session property key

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
```

### 2. Define the dynamic profile

A `DynamicProfile` body selects one active profile branch:

```swift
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
```

### 3. Initialize the session and retain it across turns

```swift
func multiTurnChat(
  standard: OpenRouterLanguageModel,
  deep: OpenRouterLanguageModel
) async throws {
  // Retain one session instance across turns to preserve the conversation transcript.
  let session = LanguageModelSession(
    profile: AssistantProfiles(standard: standard, deep: deep)
  )

  // Turn 1: standard profile is active by default
  let firstResponse = try await session.respond(to: "Suggest a project idea.")
  print(firstResponse.content)

  // Switch profile mid-conversation via SessionPropertyValues
  session.properties.useDeepModel = true

  // Turn 2: deep profile executes with full previous transcript preserved
  let secondResponse = try await session.respond(to: "Analyze the risks of that idea.")
  print(secondResponse.content)
}
```

## Checklist for a multi-profile app

1. Refresh catalog; filter with `ModelUseCase` (e.g. `.freeAgent`).
2. Read `uiConfiguration` before enabling tools / reasoning UI.
3. Construct **one** `OpenRouterLanguageModel` per profile role (free agent vs paid deep).
4. Put each model into a `Profile` via `.model(...)`.
5. Open one `LanguageModelSession` via `LanguageModelSession(profile:)`.
6. Activate the profile that matches the turn via `SessionPropertyValues` (e.g., `session.properties.useDeepModel = true`).
7. Keep OpenRouter plugins (`web`, `file-parser`) on the model instance, not on the Apple profile.
8. Retain the `LanguageModelSession` instance across turns to maintain conversation history.

## Cross-provider caution

Transcript is shared; **reasoning and tool payloads** may not round-trip cleanly between on-device Apple and OpenRouter free/paid backends. Prefer keeping multi-step tool loops on a single backend when possible.

## OS 27 release & compatibility

This guide reflects the released OS 27 Foundation Models SDK (Xcode 27). The package remains an early **0.x** release.
For platform coverage, verified runtime behaviors, and remaining verification limits, see [Testing.md](./Testing.md).
