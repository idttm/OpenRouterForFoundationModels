# Security

How OpenRouterForFoundationModels handles credentials, endpoints, and headers. Prefer **proxy auth** for any shipping client.

## Threat model (summary)

| Risk | Mitigation in this package |
| --- | --- |
| API key in binary / logs | Document `.apiKey` as **dev-only**; redact `AuthMode` descriptions |
| Key sent to attacker-controlled host | `EndpointPolicy` allows apiKey only on `openrouter.ai` hosts |
| Proxy header injection (`Authorization` overwrite) | Protected header names stripped |
| Secrets in error UI | `OpenRouterError.sanitize` redacts credential-shaped text |
| HTTP cleartext to arbitrary hosts | Proxy URLs must be HTTPS (loopback HTTP only) |

---

## Auth modes

### `.apiKey` — development

```swift
AuthMode.apiKey("sk-or-…")
```

- The key leaves the device as `Authorization: Bearer …` toward OpenRouter.
- **Do not** ship a hardcoded key in an App Store binary; anyone can extract it.
- Empty key → `OpenRouterError.missingOrInvalidCredential` at request time.
- `description` / `debugDescription` never print the key — only `<redacted N chars>` or `<empty>`.

### `.proxied` — production

```swift
AuthMode.proxied(headers: [
  "X-App-Token": sessionTokenFromYourBackend
])
```

- App traffic goes to **your** `baseURL` (relay).
- Relay attaches the real OpenRouter key server-side.
- Client headers are **sanitized**; they cannot set `Authorization` or other protected fields.
- `embedsClientSecret` is `false` for proxied mode.

---

## EndpointPolicy

Shared validation used by `OpenRouterExecutor` and `OpenRouterModelCatalog`.

### API key + baseURL

When auth is `.apiKey`:

1. Scheme must be **https**
2. Host must be in `trustedAPIKeyHosts`:
   - `openrouter.ai`
   - `www.openrouter.ai`
3. URL must not embed user/password credentials

Custom bases (your API, staging mirrors, mitm proxies) require **`.proxied`**, not apiKey.

```swift
// Allowed
OpenRouterLanguageModel(name: id, auth: .apiKey(key))
// baseURL defaults to https://openrouter.ai/api/v1

// Rejected — would exfiltrate the key
OpenRouterLanguageModel(
  name: id,
  auth: .apiKey(key),
  baseURL: URL(string: "https://evil.example/v1")!
)
// throws OpenRouterError.invalidEndpoint
```

### Proxied baseURL

When auth is `.proxied`:

| Allowed | Notes |
| --- | --- |
| `https://…` | Production relays |
| `http://localhost` | Local relay development |
| `http://127.0.0.1` | Local relay development |
| `http://[::1]` | Local relay development |

Other `http://` hosts are rejected. Embedded credentials in the URL are always rejected.

### Header sanitization

`EndpointPolicy.sanitizeProxyHeaders` (also exposed as `AuthMode.sanitizedProxyHeaders`):

1. Strip CR/LF from names and values (header injection)
2. Drop empty names
3. Drop **protected** names (case-insensitive), including:
   - `authorization`, `proxy-authorization`, `proxy-authenticate`
   - `host`, `cookie`, `set-cookie`
   - `content-length`, `transfer-encoding`, `connection`
4. Drop `content-type` and `user-agent` overrides (package sets transport defaults)

Safe pattern: send only app-defined headers such as `X-App-Token`, `X-User-Id`, or a short-lived session JWT.

---

## Key handling recommendations

| Environment | Practice |
| --- | --- |
| Local CLI | `OPENROUTER_API_KEY` env var; never commit |
| iOS demo | Keychain only (see OpenRouterDemo Settings) |
| Production app | `.proxied` + HTTPS relay; OpenRouter key only on server |
| CI live tests | Secret store → env; filter with `--filter LiveOpenRouter` |
| Logs / analytics | Log `AuthMode` description (redacted), never raw headers with tokens |

Placeholder form in docs and samples: `sk-or-…`.

---

## Proxy vs apiKey (decision guide)

```text
Need OpenRouter from a shipping app?
  └─ Yes → AuthMode.proxied + your HTTPS baseURL
            Server holds sk-or-… and rate-limits clients

Local experiment / CLI / unit demos?
  └─ Yes → AuthMode.apiKey from env or Keychain
            baseURL stays on openrouter.ai
```

Catalog and chat/completions both honor the same auth mode: proxied headers are applied on `GET /models` and `POST /chat/completions`.

---

## Error and log hygiene

- Public failures map to `OpenRouterError` or `LanguageModelError` — not internal `APIError`.
- `OpenRouterError.sanitize` redacts patterns resembling:
  - `sk-or-…` OpenRouter keys
  - Generic `sk-…` secrets
  - `Bearer …` tokens
  - `X-App-Token: …` style assignments
- Prefer showing `error.localizedDescription` (already sanitized for `OpenRouterError`) rather than dumping raw response bodies into UI.

---

## Provider privacy routing

OpenRouter can prefer zero-data-retention providers:

```swift
OpenRouterLanguageModel(
  name: id,
  auth: auth,
  provider: .init(zdr: true, dataCollection: .deny)
)
```

Traffic still leaves the device. Document cloud processing in your privacy policy. This package does not implement on-device inference.

---

## Demo app notes

OpenRouterDemo (iOS 27):

- Stores API keys in **Keychain**
- Requires **HTTPS** proxy URLs (loopback HTTP allowed)
- Shows a dismissible notice when API-key mode is active
- Migrates legacy UserDefaults tokens into Keychain when present

Package behavior is independent of the demo; apps should mirror these patterns.

---

## Related docs

- [GettingStarted.md](./GettingStarted.md) — first auth setup
- [Architecture.md](./Architecture.md) — where policy runs in the pipeline
- [APIReference.md](./APIReference.md) — `AuthMode` / `EndpointPolicy` members
