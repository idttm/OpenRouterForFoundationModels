# Migration notes

Short guidance for apps adopting current package behavior around **capability strictness**, **catalog resolve**, and **free models**.

These are not SemVer major breaks from a published stable line (the package is still early **0.x**; the OS 27 APIs it targets are now **released**, not beta), but they change what “works by accident” versus what fails fast with honest errors.

---

## 1. Capability strictness (`strictCapabilities`)

### Default

`OpenRouterLanguageModel` defaults to **`strictCapabilities: true`**.

Under strict mode, `RequestBuilder` **throws** when the request asks for something the model's declared capabilities (catalog or explicit) do not include. An id-only model declares `.permissiveUnknown`, so nothing is gated for it.

| Request needs | Capabilities do not include | Strict result (since 0.2.0) |
| --- | --- | --- |
| Client tools | `toolCalling == false` | `LanguageModelError.unsupportedCapability(.toolCalling)` |
| Image parts | `vision == false` | `LanguageModelError.unsupportedCapability(.vision)` |
| Guided / `@Generable` schema | `guidedGeneration == false` | `LanguageModelError.unsupportedCapability(.guidedGeneration)` |
| Fixed `reasoning:` | `reasoning == false` (or disallowed disable when mandatory) | `LanguageModelError.unsupportedCapability(.reasoning)` |

Before: `OpenRouterError.unsupportedCapability` (and `unsupportedGenerationGuide` for schemas). The old value is still available as `error.openRouterError`. Framework reasoning hints are never enforced.

Under **non-strict** (`strictCapabilities: false`):

- Tools are **dropped** (not sent)
- Image parts are **stripped** to text-only
- Guided schema is **omitted** (request proceeds without structured output)
- Unsupported reasoning may be **omitted** rather than thrown (policy-dependent)

### Why this matters

Free models often return **HTTP 500** when sent tools or vision without real support. Strict mode fails earlier with a clear `LanguageModelError.unsupportedCapability` instead of an opaque upstream failure.

### Migration

1. Resolve models from the catalog (or filter with `ModelUseCase`) so capabilities are honest.
2. Gate UI: only attach tools / show attach-image when `uiConfiguration` allows it.
3. Keep the default `strictCapabilities: true` for product builds.
4. Use `strictCapabilities: false` only for exploratory tooling where silent degradation is acceptable.

```swift
// Product — prefer strict + catalog
let model = OpenRouterLanguageModel(
  catalogModel: resolved,
  auth: auth,
  strictCapabilities: true  // default
)

// Experiments only
let loose = OpenRouterLanguageModel(
  name: "some/unknown:free",
  auth: auth,
  strictCapabilities: false
)
```

---

## 2. `resolve` vs `resolveIfPresent`

### `resolve(id:refreshIfNeeded:)`

- Returns a **catalog-backed** model when the id exists.
- Throws `ModelCatalogError.unknownModel` or `.catalogEmpty` when missing.
- Refreshes once when `refreshIfNeeded` is true and the id is not cached.

Use when the id is user-selected from the catalog or you want hard failure on typos.

### `resolveIfPresent(id:refreshIfNeeded:)`

Soft fallback applies **only** to unknown ids / empty catalog after a successful resolve attempt:

| Outcome | Behavior |
| --- | --- |
| Id found | Catalog model (`isCatalogBacked == true`) |
| Unknown id / empty catalog | `OpenRouterModel` with `capabilities == .unknown` (tools/reasoning off) |
| Network / HTTP / auth failure | **Rethrows** — does not pretend the model is fine |

### Migration

Earlier soft-resolve patterns sometimes swallowed transport errors as “unknown model.” That is no longer correct:

```swift
// Prefer
do {
  let model = try await catalog.resolveIfPresent(id: typed)
  // If !model.isCatalogBacked, treat capabilities as unknown
} catch {
  // Show network / auth error — do not invent capabilities
}

// Hard path for known pickers
let model = try await catalog.resolve(id: selectedID)
```

Raw `OpenRouterLanguageModel(name: "org/x:free", auth:)` works and sends everything (`.permissiveUnknown`); resolve when you need honest capabilities.

---

## 3. Free models — recommended habits

| Habit | Reason |
| --- | --- |
| Call `catalog.refresh()` before free pickers | Live list and prices change |
| Use `models(for: .freeAgent)` (etc.) | Filters by advertised tools/reasoning |
| Read `uiConfiguration` before enabling tools/effort UI | Avoid blind toggles |
| Prefer `catalogModel:` initializer | Applies `suggestedReasoning` when wanted |
| Prefer cheap `:free` ids in automated tests | Live suite documents preferred free list |
| Expect free-tier **upstream 500s** | Retry another free candidate; not always a client bug |

Free detection (any of):

1. Id suffix `:free`
2. Id `openrouter/free`
3. Prompt and completion prices both present and zero

Details: [CatalogAndFreeModels.md](./CatalogAndFreeModels.md).

---

## 4. Public errors (no `APIError` leak)

HTTP and API failures map to:

- `OpenRouterError` (credentials, credits, HTTP status, empty stream, endpoint policy, …)
- `LanguageModelError` (rate limit, context length, timeout, unsupported guide)
- `CancellationError` (including mapped `URLError.cancelled`)

### Migration

```swift
// Switch on public types only
catch let error as OpenRouterError {
  // …
} catch let error as LanguageModelError {
  // …
} catch is CancellationError {
  // user stopped generation
}
```

Do not depend on package-internal `APIError` from `OpenRouterAPI`.

Empty or too-malformed SSE streams throw (`OpenRouterError.emptyStream` or mapped upstream) instead of succeeding with blank content.

---

## 5. Endpoint policy (apiKey + custom baseURL)

`.apiKey` **cannot** pair with arbitrary `baseURL`. Only `openrouter.ai` hosts are allowed. Custom bases require `.proxied`.

If an older sample used:

```swift
// No longer allowed with apiKey
OpenRouterLanguageModel(name: id, auth: .apiKey(key), baseURL: myRelay)
```

Migrate to:

```swift
OpenRouterLanguageModel(
  name: id,
  auth: .proxied(headers: ["X-App-Token": token]),
  baseURL: myRelay
)
```

See [SECURITY.md](./SECURITY.md).

---

## 6. OS 27 released-SDK notes

The beta-SDK framing no longer applies: the OS 27 Foundation Models server-side APIs are **released**. The package remains early **0.x**. Reference environment: Xcode 27.0 (build 27A266a) on macOS 27.0 (build 26A428).

Released-SDK changes to be aware of:

- `Transcript.Segment.custom` no longer exists. The stable segment cases are `text`, `structure`, and `attachment`; the structured initializer uses `schemaName`.
- Rebuild the package and OpenRouterDemo against Xcode 27, and re-check Dynamic Profile DSL names ([DynamicProfiles.md](./DynamicProfiles.md)).
- Re-run offline tests, plus a live free-model smoke test if you have a key, before assuming prior results still hold.
- Update [FeatureMatrix.md](./FeatureMatrix.md) if Apple or package APIs shifted.

Tested platforms, limits, and verification status live in [Testing.md](./Testing.md) (maintained separately). No test results are claimed here.

---

## Related docs

- [GettingStarted.md](./GettingStarted.md)
- [APIReference.md](./APIReference.md)
- [SECURITY.md](./SECURITY.md)
- [Architecture.md](./Architecture.md)
