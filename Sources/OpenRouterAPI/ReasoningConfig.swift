import Foundation

/// OpenRouter unified `reasoning` request object.
///
/// See: https://openrouter.ai/docs/guides/best-practices/reasoning-tokens
public struct OpenRouterReasoningConfig: Sendable, Hashable, Codable {
  /// OpenAI-style effort level. Mutually exclusive with ``maxTokens`` in spirit;
  /// both may be set and OpenRouter maps as needed.
  public var effort: Effort?
  /// Anthropic-style token budget for reasoning.
  public var maxTokens: Int?
  /// When true, model reasons but reasoning tokens are omitted from the response.
  public var exclude: Bool?
  /// Enable reasoning with defaults when no effort/maxTokens is set.
  public var enabled: Bool?

  public init(
    effort: Effort? = nil,
    maxTokens: Int? = nil,
    exclude: Bool? = nil,
    enabled: Bool? = nil
  ) {
    self.effort = effort
    self.maxTokens = maxTokens
    self.exclude = exclude
    self.enabled = enabled
  }

  public enum Effort: String, Sendable, Hashable, Codable, CaseIterable {
    case max
    case xhigh
    case high
    case medium
    case low
    case minimal
    /// `"none"`: no reasoning. Named `disabled`, not `none`, so that
    /// `effort: .disabled` can never be read as `Optional.none` (which sends
    /// no `effort` at all).
    case disabled = "none"
  }

  private enum CodingKeys: String, CodingKey {
    case effort, exclude, enabled
    case maxTokens = "max_tokens"
  }
}
