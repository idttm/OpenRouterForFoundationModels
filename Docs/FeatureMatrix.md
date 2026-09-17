# Feature matrix

Living checklist: **package capability → demo surface → docs**.

Update this file **and** `Examples/DemoApp/OpenRouterDemo/Support/FeatureMatrix.swift` together when public APIs change. See [MAINTENANCE.md](./MAINTENANCE.md).

**Validation:** See [Testing.md](Testing.md) for reproducible checks and release notes for version-specific results. SDK compilation does not establish live-provider or signed-device acceptance.

| ID | Capability | Package API | Demo surface | Doc |
| --- | --- | --- | --- | --- |
| auth-apikey | API key auth (dev) | `AuthMode.apiKey` | Settings → API Key | [SECURITY.md](./SECURITY.md) |
| auth-proxied | Proxied auth (prod pattern) | `AuthMode.proxied` + `baseURL` | Settings → Proxied | [SECURITY.md](./SECURITY.md) |
| catalog-refresh | Live model catalog | `OpenRouterModelCatalog.refresh` | Catalog → Refresh | [CatalogAndFreeModels.md](./CatalogAndFreeModels.md) |
| catalog-free | Free filters / use cases | `ModelUseCase`, `ModelFilter` | Catalog chips | [CatalogAndFreeModels.md](./CatalogAndFreeModels.md) |
| catalog-resolve | Resolve hand-typed id | `resolve` / `resolveIfPresent` | Catalog resolve field | [CatalogAndFreeModels.md](./CatalogAndFreeModels.md), [Migration.md](./Migration.md) |
| ui-config | UI configuration | `ModelUIConfiguration` | Catalog badges / Chat header | [CatalogAndFreeModels.md](./CatalogAndFreeModels.md) |
| chat-stream | Streaming chat | `LanguageModelSession.streamResponse` | Chat tab | [DemoApp.md](./DemoApp.md) |
| reasoning | Reasoning effort | `OpenRouterReasoning` | Chat Effort menu + Settings | [Architecture.md](./Architecture.md#reasoning-policy) |
| client-tools | Client-side tools | `Tool` + session `tools:` | Labs → Client tools | [DemoApp.md](./DemoApp.md) |
| plugins | OpenRouter plugins | `OpenRouterPlugin` | Labs → Plugins & provider | [Architecture.md](./Architecture.md), [APIReference.md](./APIReference.md) |
| provider | Provider preferences | `ProviderPreferences` | Labs → Plugins & provider | [Architecture.md](./Architecture.md), [APIReference.md](./APIReference.md) |
| fallbacks | Model fallbacks | `fallbackModels:` | Labs → Plugins & provider | [APIReference.md](./APIReference.md) |
| guided | Guided / structured output | `@Generable` + `respond(generating:)` | Labs → Guided generation | [DemoApp.md](./DemoApp.md), [Migration.md](./Migration.md) |
| profiles | Dynamic Profiles | `LanguageModelSession.Profile` + `.model` | Labs → Dynamic Profiles | [DynamicProfiles.md](./DynamicProfiles.md) |
| errors | Error mapping | `OpenRouterError` / `ErrorMapper` | All tabs | [Architecture.md](./Architecture.md), [APIReference.md](./APIReference.md) |
| attribution | App attribution headers | `AppAttribution` | `ModelFactory` (automatic) | [APIReference.md](./APIReference.md) |
| strict-caps | Capability strictness | `strictCapabilities` | Labs / product defaults | [Migration.md](./Migration.md) |

## OS requirement (checked)

| Surface | Minimum OS |
| --- | --- |
| Package `platforms` in `Package.swift` | iOS / macOS / visionOS / watchOS **27.0** |
| `LanguageModelSession(model: some LanguageModel, …)` | **iOS 27** |
| Dynamic Profiles / `SessionPropertyKey` | **iOS 27** |
| Demo app `IPHONEOS_DEPLOYMENT_TARGET` | **27.0** |

On-device `SystemLanguageModel` exists on earlier OS versions, but **server-side providers** (this package) and the demo deliberately track **OS 27 only**.

Current transport and SDK contract fixes (stream errors, reasoning replay, sampling seeds, image orientation) are recorded in [Testing.md](Testing.md).
