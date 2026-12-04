import Foundation

extension OpenRouterClient {
  /// Where an ``OpenRouterClient`` sends requests and how it authenticates
  /// them.
  ///
  /// The client checks the pairing of ``auth`` and ``baseURL`` before it
  /// builds or sends anything, with the same rule as a session's
  /// `EndpointPolicy`: an API key goes only to OpenRouter's own host over
  /// HTTPS; a relay (``AuthMode/proxied(headers:)``) is any HTTPS host, or
  /// plain HTTP to a loopback address. A request that breaks it throws
  /// ``OpenRouterEndpointError``.
  ///
  /// The description never contains the key or a relay header's value.
  public struct Configuration: Sendable, Hashable {
    /// The session path's ``AuthMode``: one auth type, one rule.
    public typealias Auth = AuthMode

    /// ``AuthMode/apiKey(_:)`` sends `Authorization: Bearer <key>` (an empty
    /// key sends no `Authorization`); ``AuthMode/proxied(headers:)`` sends the
    /// relay's own headers, sanitised, and no key.
    public var auth: AuthMode
    /// The API root: requests go to `<baseURL>/chat/completions` and
    /// `<baseURL>/models`.
    public var baseURL: URL
    /// Optional `HTTP-Referer` and `X-OpenRouter-Title` headers OpenRouter
    /// uses to attribute traffic to your app.
    public var appAttribution: AppAttribution?
    /// Retries for ``OpenRouterClient/send(_:headers:deadline:)`` and
    /// ``OpenRouterClient/sendWithHTTPDetails(_:headers:deadline:)``: the same
    /// rule as a session's (retryable statuses, `Retry-After`, backoff,
    /// attempt cap). ``OpenRouterRetryPolicy/disabled`` (the default) sends
    /// once. Streams and ``OpenRouterClient/listModels(headers:)`` are never
    /// retried.
    public var retryPolicy: OpenRouterRetryPolicy

    /// OpenRouter's API root, `https://openrouter.ai/api/v1`.
    public static let defaultBaseURL = URL(string: "https://openrouter.ai/api/v1")!

    public init(
      auth: AuthMode,
      baseURL: URL = Configuration.defaultBaseURL,
      appAttribution: AppAttribution? = nil,
      retryPolicy: OpenRouterRetryPolicy = .disabled
    ) {
      self.auth = auth
      self.baseURL = baseURL
      self.appAttribution = appAttribution
      self.retryPolicy = retryPolicy
    }

    /// Throws ``OpenRouterEndpointError`` when ``auth`` may not be sent to
    /// ``baseURL``. Every request path calls it first.
    public func validate() throws {
      if let violation = EndpointRule.violation(of: baseURL, sendsKey: auth.sendsKey) {
        throw OpenRouterEndpointError(violation)
      }
    }
  }
}

extension OpenRouterClient.Configuration: CustomStringConvertible, CustomDebugStringConvertible,
  CustomReflectable
{
  /// The auth mode (redacted), base URL (without user info or query) and
  /// retry count; never the key or a relay header's value.
  public var description: String {
    "OpenRouterClient.Configuration(auth: \(auth), baseURL: \(printableBaseURL), "
      + "maxRetries: \(retryPolicy.maxRetries))"
  }

  public var debugDescription: String { description }

  /// What `dump` and debuggers show: the same as ``description``.
  public var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "auth": auth.description,
        "baseURL": printableBaseURL,
        "maxRetries": retryPolicy.maxRetries,
      ],
      displayStyle: .struct
    )
  }

  private var printableBaseURL: String {
    guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
      return "<unprintable>"
    }
    components.user = nil
    components.password = nil
    components.query = nil
    components.fragment = nil
    return components.string ?? "<unprintable>"
  }
}
