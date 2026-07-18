# Security Policy

## Supported versions

Security fixes are applied to the latest release on the default branch. Upgrade to the newest tagged version when a fix is published.

## Reporting a vulnerability

Please **do not** open a public issue for security-sensitive reports.

Use [GitHub Security Advisories](https://github.com/idttm/OpenRouterForFoundationModels/security/advisories/new) for `idttm/OpenRouterForFoundationModels` so maintainers can coordinate a private fix and disclosure.

If GitHub advisories are unavailable, open a private report via the repository’s security contact settings (when configured).

## Operational security (developers)

This package talks to cloud models. Credentials, endpoint policy, and production proxy guidance live in **[Docs/SECURITY.md](Docs/SECURITY.md)**.

**Never commit API keys.** Use environment variables (see `.env.example`) or a Keychain-backed store. Prefer `.proxied` auth for shipping clients.
