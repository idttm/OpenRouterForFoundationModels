import Foundation
import FoundationModels

/// Keys and helpers for the cost and routing details this package reports
/// through Foundation Models usage.
///
/// How Foundation Models accounts usage (measured on the iOS / macOS 27 SDK):
/// - `session.usage` sums **token counts** over every model step of the
///   session, including each tool round. Its `metadata` stays empty: the
///   framework does not merge usage metadata across steps.
/// - `response.usage` (the value `respond(…)` returns) is the usage of the
///   **last** step of that turn only — tokens and metadata alike.
///
/// So every step reports its own figures, and the last step of a turn also
/// carries the running total of the turn:
///
/// ```swift
/// let response = try await session.respond(to: "…")   // may run tool rounds
/// let turn = OpenRouterUsageMetadata.costOfTurn(from: response.usage)  // all rounds
/// let spent = OpenRouterUsageMetadata.totalCost(in: session.transcript)  // session
/// ```
///
/// Each step's cost is also recorded on the transcript (on the step's first
/// `Transcript.ToolCall`, or on its `Transcript.Response`), which is what
/// ``totalCost(in:)`` sums. Trimming the transcript removes those records.
public enum OpenRouterUsageMetadata {
  /// This step's cost in OpenRouter credits (`Double`).
  public static let cost = "openrouter.cost"
  /// Cost of the whole turn so far — every tool round since the last prompt,
  /// including this step (`Double`). On `response.usage` this is the turn total.
  public static let turnCost = "openrouter.turn_cost"
  /// What the upstream provider charged for this step (`Double`), from
  /// `cost_details.upstream_inference_cost`.
  public static let upstreamCost = "openrouter.upstream_cost"
  /// Whether this step ran on the account's own provider key (`Bool`).
  public static let isBYOK = "openrouter.is_byok"
  /// Prompt-cache tokens written by this step (`Int`).
  public static let cacheWriteTokens = "openrouter.cache_write_tokens"
  /// The model that served this step after routing and fallbacks (`String`).
  public static let model = "openrouter.model"
  /// OpenRouter's generation id for this step (`String`), usable with `/generation`.
  public static let generationID = "openrouter.request_id"
  /// HTTP attempts this step took (`Int`), present only when it was retried
  /// (see ``OpenRouterRetryPolicy``); absent means one attempt.
  public static let attempts = "openrouter.attempts"

  /// HTTP attempts of the step `usage` belongs to (1 when it was not retried).
  public static func attempts(from usage: LanguageModelSession.Usage) -> Int {
    number(usage.metadata[Self.attempts]).map { Int($0) } ?? 1
  }

  /// The cost of the turn a response belongs to, summed over all its tool
  /// rounds. `nil` when OpenRouter reported no cost.
  public static func costOfTurn(from usage: LanguageModelSession.Usage) -> Double? {
    number(usage.metadata[Self.turnCost]) ?? number(usage.metadata[Self.cost])
  }

  /// The cost of every step recorded in `transcript` — the session total for
  /// an untrimmed session transcript.
  public static func totalCost(in transcript: Transcript) -> Double {
    stepCosts(in: transcript).reduce(0, +)
  }

  /// Cost already spent in the current turn: the steps after the last prompt.
  static func priorTurnCost(in transcript: Transcript) -> Double {
    let start = transcript.lastIndex { entry in
      if case .prompt = entry { return true }
      return false
    }
    let first = start.map { $0 + 1 } ?? transcript.startIndex
    return stepCosts(in: transcript[first...]).reduce(0, +)
  }

  private static func stepCosts(in entries: some Sequence<Transcript.Entry>) -> [Double] {
    var costs: [Double] = []
    for entry in entries {
      switch entry {
      case .response(let response):
        if let value = number(response.metadata[Self.cost]) { costs.append(value) }
      case .toolCalls(let calls):
        for call in calls {
          if let value = number(call.metadata[Self.cost]) { costs.append(value) }
        }
      default:
        break
      }
    }
    return costs
  }

  private static func number(_ content: GeneratedContent?) -> Double? {
    guard let content else { return nil }
    switch content.kind {
    case .number(let value): return value
    case .string(let text): return Double(text)
    default: return nil
    }
  }
}
