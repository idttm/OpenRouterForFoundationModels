import Foundation

/// Optional headers OpenRouter uses to attribute traffic to your app in rankings.
public struct AppAttribution: Sendable, Hashable {
  /// Sent as `HTTP-Referer`.
  public var referer: String?
  /// Sent as `X-OpenRouter-Title`.
  public var title: String?

  public init(referer: String? = nil, title: String? = nil) {
    self.referer = referer
    self.title = title
  }
}
