# Dynamic Profiles + OpenRouter

Apple’s **Dynamic Profiles** (Foundation Models, OS 27) swap model / tools / instructions **inside one session**. This package only supplies `OpenRouterLanguageModel` (`LanguageModel`). Profiles are entirely Apple’s session API.

Full product-oriented write-up lives in the root [README](../README.md#dynamic-profiles-apple). Docs index: [README.md](./README.md).

## Mental model

| Layer | Owner | Responsibility |
| --- | --- | --- |
| `LanguageModelSession` | Apple | Transcript, profile activation, client tools |
| `Profile` / `DynamicProfile` | Apple | Per-agent model + instructions + modifiers |
| `OpenRouterLanguageModel` | This package | Wire HTTP, routing, free catalog, reasoning, plugins |
| `OpenRouterModelCatalog` | This package | Free filters, resolve id → capabilities / UI config |

## Checklist for a multi-profile app

1. Refresh catalog; filter with `ModelUseCase` (e.g. `.freeAgent`).
2. Read `uiConfiguration` before enabling tools / reasoning UI.
3. Construct **one** `OpenRouterLanguageModel` per profile role (free agent vs paid deep).
4. Put each model into a `Profile` via `.model(...)`.
5. Open one `LanguageModelSession` from the dynamic profile root.
6. Activate the profile that matches the turn (local / free / paid).
7. Keep OpenRouter plugins (`web`, `file-parser`) on the model instance, not on the Apple profile.

## Cross-provider caution

Transcript is shared; **reasoning and tool payloads** may not round-trip cleanly between on-device Apple and OpenRouter free/paid backends. Prefer keeping multi-step tool loops on a single backend when possible.

## Beta

Confirm initializer and activation names against the current Xcode 27 `LanguageModelSession` documentation when you upgrade the beta.
