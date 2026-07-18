import Foundation

package struct Configuration: Sendable {
  package enum Auth: Sendable, Hashable {
    /// `Authorization: Bearer <key>`.
    case apiKey(String)
    /// No credential. Use when a proxy adds auth server-side, or when the
    /// caller injects headers per request.
    case none
  }

  package var auth: Auth
  package var baseURL: URL
  /// Optional app attribution headers for OpenRouter rankings.
  package var httpReferer: String?
  package var appTitle: String?

  package init(
    auth: Auth,
    baseURL: URL = URL(string: "https://openrouter.ai/api/v1")!,
    httpReferer: String? = nil,
    appTitle: String? = nil
  ) {
    self.auth = auth
    self.baseURL = baseURL
    self.httpReferer = httpReferer
    self.appTitle = appTitle
  }
}
