import Foundation

/// OpenRouter unified `reasoning` request object.
///
/// See: https://openrouter.ai/docs/guides/best-practices/reasoning-tokens
package struct ReasoningConfig: Sendable, Hashable, Codable {
  /// OpenAI-style effort level. Mutually exclusive with ``maxTokens`` in spirit;
  /// both may be set and OpenRouter maps as needed.
  package var effort: Effort?
  /// Anthropic-style token budget for reasoning.
  package var maxTokens: Int?
  /// When true, model reasons but reasoning tokens are omitted from the response.
  package var exclude: Bool?
  /// Enable reasoning with defaults when no effort/maxTokens is set.
  package var enabled: Bool?

  package init(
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

  package enum Effort: String, Sendable, Hashable, Codable, CaseIterable {
    case max
    case xhigh
    case high
    case medium
    case low
    case minimal
    case none
  }

  private enum CodingKeys: String, CodingKey {
    case effort, exclude, enabled
    case maxTokens = "max_tokens"
  }
}
