# OpenRouterDemo

Full-matrix **iOS 27** reference app for [OpenRouterForFoundationModels](../README.md).

| | |
| --- | --- |
| Location | [`Examples/DemoApp`](../Examples/DemoApp) |
| App name | **OpenRouterDemo** |
| Bundle id | `com.openrouter.OpenRouterDemo` |
| Package link | Local path to repo root (`../../`) |

## Why iOS 27 only?

Apple’s Foundation Models **server-side** `LanguageModel` provider API requires **OS 27**. The package and demo both target **27.0**.

## Open & run

```sh
cd Examples/DemoApp
xcodegen generate   # only if you changed project.yml
open OpenRouterDemo.xcodeproj
```

1. Select an **iOS 27** simulator or device.
2. Set **your** Development Team under Signing (repo ships with an empty team id).
3. Run **OpenRouterDemo**.
4. **Settings** → paste OpenRouter key → **Save key to Keychain**.
5. **Catalog** → **Refresh** → pick a model → **Open Chat**.

Secrets stay in the device/simulator **Keychain**. Do not commit keys, `.env` files, or exports.

## Tabs

| Tab | Purpose |
| --- | --- |
| **Catalog** | Live models, free use-case chips, resolve, jump to Chat |
| **Chat** | Streaming; effort menu; hide keyboard (Done / chevron / tap transcript / drag) |
| **Labs** | Framework tests, Docs, Tools, Guided, Profiles, Plugins |
| **Matrix** | Capability checklist + links to Docs / tests |
| **Settings** | Auth, effort, security notices, docs, tests |

### Hide keyboard (Chat)

Same patterns as common iOS chat apps:

1. **Chevron** in the composer when the field is focused  
2. System **Done** on the keyboard toolbar  
3. **Tap** the transcript / background  
4. **Drag** the message list (interactive scroll dismiss)  
5. **Send** or **Clear** resigns first responder  

### Effort in Chat

Header **Effort** menu writes `DemoSettings.effort` (same store as Settings). Options prefer catalog `effortOptions` when the model advertises reasoning.

### Framework tests

**Labs → Run framework tests** (also reachable from Matrix / Settings): multi-select or **Run all** — catalog refresh, resolve, stream, guided, tools, plugins wire-up, and related checks.

### Docs in the app

**Labs / Matrix / Settings → Documentation** opens the bundled package `Docs/*.md` folder.

## Security UX

- Dev API-key notice is a **dismissible card** under content (not a permanent overlay on the nav bar).
- A permanent reminder stays on **Settings** while API-key mode is active.
- Secrets: **Keychain only**.
- Proxy URL: **HTTPS** required (loopback HTTP allowed for local proxies).

## Architecture (demo)

```text
DemoEnvironment (@Observable)
  · selectedTab (Catalog / Chat / Labs / Matrix / Settings)
  · DemoSettings (Keychain + UserDefaults for non-secrets)
  · OpenRouterModelCatalog actor

ModelFactory → OpenRouterLanguageModel / LanguageModelSession
```

## Project layout

```text
Examples/DemoApp/
  project.yml                 # XcodeGen source of truth
  OpenRouterDemo.xcodeproj/   # Generated / checked-in project
  OpenRouterDemo/
    App/                      # @main + root tabs
    Features/                 # Catalog, Chat, Labs, Matrix, Settings, …
    Support/                  # DemoEnvironment, Keychain, ModelFactory
    Resources/                # Info.plist, assets
  README.md
```

## Updating when the package changes

See [MAINTENANCE.md](./MAINTENANCE.md) and [FeatureMatrix.md](./FeatureMatrix.md).
