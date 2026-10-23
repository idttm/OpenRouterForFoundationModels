# Documentation index

Guides for **OpenRouterForFoundationModels** — a Swift package that bridges [OpenRouter](https://openrouter.ai) to Apple’s [Foundation Models](https://developer.apple.com/documentation/foundationmodels) `LanguageModel` API.

> Requires **OS 27** (iOS / macOS / visionOS / watchOS) and **Xcode 27**. The package is early **0.x** and targets the released server-side Foundation Models APIs.

## Start here

| Guide | Description |
| --- | --- |
| [GettingStarted.md](./GettingStarted.md) | Install the package, first session, free models, auth modes, env key |
| [APIReference.md](./APIReference.md) | Public types, methods, and errors (from source) |
| [SECURITY.md](./SECURITY.md) | `EndpointPolicy`, `AuthMode`, header sanitization, key vs proxy, reporting |
| [Migration.md](./Migration.md) | Capability strictness, `resolveIfPresent`, free-model habits |

## Architecture & catalog

| Guide | Description |
| --- | --- |
| [Architecture.md](./Architecture.md) | Modules, request pipeline, catalog, reasoning policy, executor cache |
| [CatalogAndFreeModels.md](./CatalogAndFreeModels.md) | Free detection, use-case filters, resolve, UI config |
| [DynamicProfiles.md](./DynamicProfiles.md) | Apple Dynamic Profiles + `OpenRouterLanguageModel` |

## Demo, testing & maintenance

| Guide | Description |
| --- | --- |
| [DemoApp.md](./DemoApp.md) | OpenRouterDemo iOS 27 reference app |
| [FeatureMatrix.md](./FeatureMatrix.md) | Capability checklist (package ↔ demo ↔ docs) |
| [Benchmarks.md](./Benchmarks.md) | Agent benchmark results against a hand-written loop, and how to reproduce them |
| [Testing.md](./Testing.md) | Offline and live test suites, free models, commands |
| [MAINTENANCE.md](./MAINTENANCE.md) | Keep package, demo, and docs aligned on API churn |
| [Publishing.md](./Publishing.md) | Maintainer guide: public repo, tags, SPM URL, key hygiene |

## Also useful

| Resource | Location |
| --- | --- |
| Package overview & quick start | [../README.md](../README.md) |
| Security policy (GitHub) | [../SECURITY.md](../SECURITY.md) |
| Changelog | [../CHANGELOG.md](../CHANGELOG.md) |
| Contributing | [../CONTRIBUTING.md](../CONTRIBUTING.md) |
| CLI example | `Examples/OpenRouterExample` |
| iOS demo | `Examples/DemoApp` |

## Recommended reading order

1. [GettingStarted.md](./GettingStarted.md) — ship a session in minutes  
2. [CatalogAndFreeModels.md](./CatalogAndFreeModels.md) — honest free-model capabilities  
3. [SECURITY.md](./SECURITY.md) — production auth (proxy, not embedded keys)  
4. [Architecture.md](./Architecture.md) — how requests flow  
5. [APIReference.md](./APIReference.md) — type-level lookup  

For product apps that switch models mid-chat, continue with [DynamicProfiles.md](./DynamicProfiles.md).
