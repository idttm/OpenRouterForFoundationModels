# Changelog

All notable changes to this project are documented here.

## Unreleased

## 0.1.2 — 2026-09-19

- Limit published contents to the package, public tests, examples, and contributor documentation.
- Add publication rules, ignore patterns, and automated checks for private files and credential patterns.
- Keep the OS 27 and OpenRouter fixes from 0.1.1; no public API changes.


## 0.1.1 — 2026-09-17

### Package

- Restore compilation against the released Xcode 27 FoundationModels SDK by removing the obsolete transcript segment case.
- Detect top-level HTTP 200 stream failures, numeric/symbolic error codes, legacy choice errors, and error finish reasons. Stop at `[DONE]` and cancel the upstream consumer.
- Preserve ordered signed/encrypted reasoning details through native transcripts, tool continuations, and later turns; avoid duplicated mirrored reasoning text.
- Forward seeded sampling exactly through `Int.max` and reject oversized seeds explicitly.
- Apply all eight image attachment orientations before PNG encoding.

### Demo and documentation

- Isolate keyboard dismissal to the main actor and clarify the Profiles demo's session lifecycle.
- Correct released OS 27 Dynamic Profile examples and document current API coverage and limits.
- Require offline tests and advertised platform/demo builds in CI.

### Verification

- 136 offline macOS tests pass (105 bridge/session, 31 API).
- iOS, watchOS, and visionOS device SDK library builds and the iOS simulator demo build pass.
- The current iOS test bundle builds, but runtime execution was not admitted due to host load. The earlier 112-test iOS pass predates these API fixes.
- Public catalog decoding succeeds for 444 models. No credentialed inference or signed-device validation was performed.

## 0.1.0 — 2026-07-18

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
