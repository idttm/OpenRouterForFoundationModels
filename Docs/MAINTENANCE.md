# Maintenance — keep package, demo, and docs in sync

This package targets **Apple Foundation Models OS 27 released APIs**. Recheck compatibility when the SDK changes. Treat **tests + demo + docs** as one release unit.

## Source of truth ladder

```text
1. Package public API + unit tests     (must pass)
2. Docs/* contracts                    (what we claim) — index: Docs/README.md
3. OpenRouterDemo + FeatureMatrix      (what users see)
4. README snippets                     (first paint)
```

When adding a guide under `Docs/`, link it from [README.md](./README.md) (docs index) and the root [README](../README.md) documentation table.

## When something changes

| Change type | Update |
| --- | --- |
| Bridge rename / new init | Package + tests + Demo `ModelFactory` + README quick start + [APIReference.md](./APIReference.md) + Architecture |
| Catalog / free / UI config | [CatalogAndFreeModels.md](./CatalogAndFreeModels.md) + Catalog tab + FeatureMatrix + [Migration.md](./Migration.md) if resolve semantics change |
| Reasoning policy | Reasoning tests + Settings effort + Architecture + APIReference |
| Auth / endpoint policy | [SECURITY.md](./SECURITY.md) + Endpoint tests + GettingStarted |
| Plugins / provider fields | Advanced tab + Architecture request path + APIReference |
| Dynamic Profiles DSL | [DynamicProfiles.md](./DynamicProfiles.md) + Profiles tab and retained-session example |
| OS 27 SDK break | Compatibility report, CI gate, Xcode version in docs |

## PR checklist

Copy into every PR that touches public API or demo:

- [ ] `swift build`
- [ ] `swift test --skip LiveOpenRouter` (macOS 27)
- [ ] Bridge tests if on OS 27 host: `swift test --filter OpenRouterForFoundationModelsTests`
- [ ] Demo builds: `xcodebuild -project Examples/DemoApp/OpenRouterDemo.xcodeproj -scheme OpenRouterDemo -destination 'generic/platform=iOS Simulator' build`
- [ ] [FeatureMatrix.md](./FeatureMatrix.md) + `FeatureMatrix.swift` updated if capability changed
- [ ] [DemoApp.md](./DemoApp.md) / README snippets still accurate
- [ ] `CHANGELOG.md` entry (if releasing)
- [ ] No API keys committed

## Release ritual

1. Tag SemVer (`0.x.y` while the package API remains provisional).
2. CHANGELOG sections: Package / Demo / Docs.
3. Manual smoke on iOS 27 simulator:
   - Settings → save key  
   - Catalog → refresh → free filter  
   - Chat → stream one reply  
   - Tools (if free agent available)  
   - Guided (if model supports JSON)  
4. Note verified **Xcode build** and **iOS runtime** in FeatureMatrix header.

## Regenerating the Xcode project

Demo uses [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```sh
cd Examples/DemoApp
xcodegen generate
```

Commit `OpenRouterDemo.xcodeproj` so contributors without XcodeGen can open it. After editing `project.yml`, regenerate and commit both.

## Feature matrix dual write

| File | Audience |
| --- | --- |
| `Docs/FeatureMatrix.md` | Humans / GitHub |
| `Examples/DemoApp/.../FeatureMatrix.swift` | In-app Matrix tab |

Keep rows aligned (same `id`s and capability names).

## CI

See [`.github/workflows/ci.yml`](../.github/workflows/ci.yml). Preferred offline suite:

```sh
swift build
swift test --skip LiveOpenRouter
```

The workflow uses the `xcode-27` runner image and requires the full offline suite plus supported device SDK and demo builds. It records toolchain/runtime versions; the hosted image is currently a preview, so local released-SDK evidence is recorded separately in [Testing.md](Testing.md). No test/build step uses `continue-on-error`. Live tests are never run in CI (no API keys).

The CI demo build requires the iOS 27 SDK.

Bridge unit tests and demo **run** need OS 27 runtime; compile against the 27 SDK can succeed earlier in some setups, but this project standardizes on **27 everywhere**.

