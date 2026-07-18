# OpenRouterDemo

iOS **27** reference app for **OpenRouterForFoundationModels**.

Use it to smoke-test catalog refresh, chat streaming, tools, guided generation, profiles, and the in-app feature matrix against a live OpenRouter key.

## Requirements

| Need | Notes |
| --- | --- |
| Xcode 27 | iOS 27 SDK / simulator or device |
| OpenRouter API key | Development only — stored in Keychain by the app |
| [XcodeGen](https://github.com/yonaskolb/XcodeGen) | Optional; only if you edit `project.yml` |

## Open

```sh
cd Examples/DemoApp
open OpenRouterDemo.xcodeproj
```

The Xcode project links the **local** Swift package at the repo root (`../../`).

Signing: `DEVELOPMENT_TEAM` ships empty — set **your** team under Signing & Capabilities before running on device.

Regenerate the project after `project.yml` changes:

```sh
cd Examples/DemoApp
xcodegen generate
```

## First run

1. **Settings** → paste OpenRouter API key → **Save key to Keychain**
2. **Catalog** → **Refresh** → pick a model → **Open Chat**
3. Explore **Labs** (framework tests, tools, guided, profiles, plugins) and **Matrix**

Do not commit API keys, Keychain exports, or local signing identity files.

## Tabs

| Tab | Purpose |
| --- | --- |
| **Catalog** | Live models, free filters, resolve |
| **Chat** | Streaming chat + reasoning effort |
| **Labs** | Tools, guided output, profiles, plugins, framework tests |
| **Matrix** | Capability checklist + docs links |
| **Settings** | Auth, effort defaults, security notices |

## Docs

- [Docs/DemoApp.md](../../Docs/DemoApp.md) — architecture and UX notes  
- [Docs/FeatureMatrix.md](../../Docs/FeatureMatrix.md) — capability map  
- [Docs/MAINTENANCE.md](../../Docs/MAINTENANCE.md) — keep package / demo / docs in sync  
