# Changelog

All notable changes to this project are documented here.

## Unreleased

### Added

- **OpenRouterDemo** — full-matrix iOS 27 reference app under `Examples/DemoApp`.
- Full docs under `Docs/` — index, GettingStarted, APIReference, Security, Migration, Architecture, Testing, catalog, demo, feature matrix, maintenance.
- Free-model live OpenRouter tests (`LiveOpenRouterTests`; opt-in via `OPENROUTER_API_KEY`; CI uses `--skip LiveOpenRouter`).
- `EndpointPolicy` — shared baseURL + proxy header rules.
- Expanded `OpenRouterError` (`http`, `emptyStream`, `invalidEndpoint`, `notFound`, `permission`).
- Framework unit tests: `RequestBuilder`, `EventTranslator` (via `GenerationEventSink`), `OpenRouterExecutor` mock transport, catalog resolve/TTL, model/UI filters.
- Package-internal `GenerationEventSink` so translator tests avoid channel back-pressure deadlocks.

### Changed

- Internal refactor: `RequestBuilder` split (Segments/Schema), cleaner `EventTranslator` / `ErrorMapper`, shared `HeaderSanitizer` for client + `EndpointPolicy`.
- Empty / malformed SSE maps to `OpenRouterError.emptyStream`.
- RequestBuilder unit tests cover tools history, vision, sampling, toolChoice, structured output.

### Security

- API key auth requires `https://openrouter.ai` host (no custom baseURL with secrets).
- Proxied headers sanitized; cannot override `Authorization` / hop-by-hop fields.
- `AuthMode` fully redacts secrets (no key prefix leak).
- Catalog validates endpoint + uses timeout-configured session; single-flight refresh.
- Demo Keychain secrets; HTTPS proxy policy; legacy UserDefaults token migration.

### Fixed (package)

- `strictCapabilities` now gates **tools** and **vision** (throw or drop).
- All HTTP errors map to public `OpenRouterError` / `LanguageModelError` (no package `APIError` leak).
- `URLError.cancelled` → `CancellationError`.
- Catalog index uses `uniquingKeysWith` (no crash on duplicate ids).
- `resolveIfPresent` only soft-falls back on unknown id (rethrows transport errors).
- SSE empty / too-many-malformed streams throw instead of silent success.

### Fixed (demo)

- Chat stream generation token (Clear/Stop race-safe); cancel shows “(cancelled)”.
- Chat UI coalesces stream updates (~40ms); resolve model before send.
- Catalog search debounced; filter prefers local cache.
- Keychain “unsaved key” hint; bootstrap re-resolves model id.
- Grok/ChatGPT-style rounded composer (not capsule).

### Demo UX (earlier)

- 5 tabs; Labs (tests + docs); dismissible dev-key notice; effort in Chat.
