import Foundation
import FoundationModels
import OpenRouterAPI

/// How an ``OpenRouterLanguageModel`` shapes and sends its requests: retries,
/// sticky routing and prompt caching, structured output, image encoding, and
/// a per-step policy.
///
/// ```swift
/// let model = OpenRouterLanguageModel(
///   name: "anthropic/claude-sonnet-5",
///   auth: .apiKey(key),
///   requestOptions: .init(promptCaching: .automatic)
/// )
/// // One conversation sticks to one provider and reuses its cache:
/// try await session.respond(
///   to: "…",
///   metadata: [OpenRouterRequestMetadata.sessionID: conversationID]
/// )
/// ```
///
/// The options are part of the executor configuration. A value that changes
/// per conversation (the session id) is better sent per request through
/// ``OpenRouterRequestMetadata``, so every conversation shares one executor.
public struct OpenRouterRequestOptions: Hashable, Sendable {
  /// Retries before any content reached the session. Default: two retries.
  public var retry: OpenRouterRetryPolicy
  /// OpenRouter `session_id` sent with every request of this model value.
  /// ``OpenRouterRequestMetadata/sessionID`` on a request wins. Blank → none.
  public var sessionID: String?
  /// `cache_control` breakpoints for providers that need explicit ones.
  /// Default: off.
  public var promptCaching: OpenRouterPromptCaching
  /// `response_format` naming and `strict`.
  public var structuredOutput: OpenRouterStructuredOutput
  /// Size and format images are sent at.
  public var images: OpenRouterImageEncoding
  /// Decides, per model request, the tools offered, `tool_choice`,
  /// `parallel_tool_calls` and a one-off instruction. `nil` (default): every
  /// request of a turn is built the same way.
  public var stepPolicy: OpenRouterStepPolicy?

  public init(
    retry: OpenRouterRetryPolicy = .default,
    sessionID: String? = nil,
    promptCaching: OpenRouterPromptCaching = .off,
    structuredOutput: OpenRouterStructuredOutput = .default,
    images: OpenRouterImageEncoding = .default,
    stepPolicy: OpenRouterStepPolicy? = nil
  ) {
    self.retry = retry
    self.sessionID = sessionID
    self.promptCaching = promptCaching
    self.structuredOutput = structuredOutput
    self.images = images
    self.stepPolicy = stepPolicy
  }

  public static let `default` = OpenRouterRequestOptions()
}

/// Per-request options, passed as `metadata:` to `respond` / `streamResponse`
/// (Foundation Models hands them to the executor as the request's metadata).
/// Values are strings.
public enum OpenRouterRequestMetadata {
  /// OpenRouter `session_id` for this request (`String`): the host's id for
  /// one conversation, so its requests stick to one provider and reuse its
  /// prompt cache. Overrides ``OpenRouterRequestOptions/sessionID``.
  public static let sessionID = "openrouter.session_id"
  /// The `response_format.json_schema.name` for this request (`String`).
  /// Overrides ``OpenRouterStructuredOutput/name``.
  public static let responseFormatName = "openrouter.response_format_name"

  /// A non-blank string stored under `key`, trimmed.
  static func string(_ key: String, in metadata: [String: GeneratedContent]) -> String? {
    guard let content = metadata[key], case .string(let raw) = content.kind else { return nil }
    let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return value.isEmpty ? nil : value
  }

  /// Every entry whose value is a string, unchanged; other values are left out.
  static func strings(in metadata: [String: GeneratedContent]) -> [String: String] {
    metadata.compactMapValues { content in
      guard case .string(let value) = content.kind else { return nil }
      return value
    }
  }
}

// MARK: - Prompt caching

/// Explicit prompt-cache breakpoints (`cache_control`).
///
/// OpenAI, DeepSeek, Grok, Moonshot and Groq models cache repeated prefixes
/// on their own; Anthropic models cache only up to a `cache_control`
/// breakpoint, and Gemini and Qwen models take one too. When enabled and the
/// model id starts with one of ``modelPrefixes``, the request marks:
/// - the system prompt (instructions; tool definitions come before it in the
///   provider's cache prefix, so they are covered as well), and
/// - with ``cachesLatestUserMessage``, the last user message, so the next
///   tool round or turn reuses the conversation so far.
///
/// Providers ignore breakpoints below their minimum cacheable length. Cache
/// reads arrive as `cachedTokenCount` on the session's usage and cache writes
/// as ``OpenRouterUsageMetadata/cacheWriteTokens``.
public struct OpenRouterPromptCaching: Hashable, Sendable {
  /// How long a provider keeps the cached prefix.
  public enum TTL: String, Hashable, Sendable {
    /// Five minutes (the providers' default).
    case fiveMinutes = "5m"
    /// One hour (Anthropic; writes cost more).
    case oneHour = "1h"
  }

  public var isEnabled: Bool
  /// `nil` sends no `ttl`, which means the provider's default.
  public var ttl: TTL?
  /// Also mark the last user message (two breakpoints of Anthropic's four).
  public var cachesLatestUserMessage: Bool
  /// Model id prefixes (lowercase) that get breakpoints.
  public var modelPrefixes: [String]

  public init(
    isEnabled: Bool,
    ttl: TTL? = nil,
    cachesLatestUserMessage: Bool = true,
    modelPrefixes: [String] = OpenRouterPromptCaching.explicitBreakpointPrefixes
  ) {
    self.isEnabled = isEnabled
    self.ttl = ttl
    self.cachesLatestUserMessage = cachesLatestUserMessage
    self.modelPrefixes = modelPrefixes
  }

  /// Families that cache only at an explicit breakpoint (or take one).
  public static let explicitBreakpointPrefixes = ["anthropic/", "google/gemini", "qwen/"]

  /// No breakpoints.
  public static let off = OpenRouterPromptCaching(isEnabled: false)
  /// Breakpoints on the system prompt and the last user message for the
  /// families in ``explicitBreakpointPrefixes``.
  public static let automatic = OpenRouterPromptCaching(isEnabled: true)

  /// Whether a request to `modelID` gets breakpoints.
  public func appliesTo(modelID: String) -> Bool {
    guard isEnabled else { return false }
    var id = modelID.lowercased()
    if id.hasPrefix("~") { id.removeFirst() }
    return modelPrefixes.contains { !$0.isEmpty && id.hasPrefix($0.lowercased()) }
  }

  var cacheControl: CacheControl {
    CacheControl(type: "ephemeral", ttl: ttl?.rawValue)
  }
}

// MARK: - Structured output

/// How a Foundation Models schema becomes `response_format.json_schema`.
///
/// The schema keeps its property order and the generation guides JSON Schema
/// can express (ranges → `minimum` / `maximum`, counts → `minItems` /
/// `maxItems`, patterns → `pattern`, choices → `enum`).
public struct OpenRouterStructuredOutput: Hashable, Sendable {
  /// When `strict: true` is sent.
  public enum Strictness: Hashable, Sendable {
    /// Strict only when strict mode accepts the schema: an object root, and
    /// every object lists all of its properties as required (Foundation
    /// Models leaves optional properties out of `required`). Otherwise
    /// `strict: false`, so the request is never rejected for it.
    case whenCompatible
    /// Always `strict: false`.
    case never
  }

  /// The `json_schema.name` sent.
  public enum Name: Hashable, Sendable {
    /// This name (characters outside `A–Z a–z 0–9 _ -` become `_`, at most 64).
    case fixed(String)
    /// The schema's own name (`GenerationSchema.name`), sanitized the same way.
    case schemaName
  }

  public var strictness: Strictness
  public var name: Name

  public init(strictness: Strictness = .whenCompatible, name: Name = .fixed("response")) {
    self.strictness = strictness
    self.name = name
  }

  /// Strict when compatible, named `"response"`.
  public static let `default` = OpenRouterStructuredOutput()
}
