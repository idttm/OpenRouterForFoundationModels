/// Re-export the low-level Chat Completions client (`OpenRouterClient`, its
/// request, response and error types), the shared `AuthMode`,
/// `OpenRouterHTTPTransport`, `OpenRouterRetryPolicy` and `AppAttribution`,
/// and the public JSON values used by schema and tool-facing APIs, so apps
/// generally need only `import OpenRouterForFoundationModels`. An app that
/// wants only the client can depend on the `OpenRouterAPI` product instead,
/// without Foundation Models.
@_exported import OpenRouterAPI
