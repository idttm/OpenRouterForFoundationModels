import Foundation
import FoundationModels
import OpenRouterForFoundationModels

/// Tokens of one turn or one scenario run, from `session.usage`.
public struct TokenCount: Sendable, Equatable {
  public var input = 0
  public var cachedInput = 0
  public var output = 0

  public init(input: Int = 0, cachedInput: Int = 0, output: Int = 0) {
    self.input = input
    self.cachedInput = cachedInput
    self.output = output
  }

  static func + (lhs: TokenCount, rhs: TokenCount) -> TokenCount {
    TokenCount(
      input: lhs.input + rhs.input, cachedInput: lhs.cachedInput + rhs.cachedInput,
      output: lhs.output + rhs.output)
  }
}

public struct TurnResult: Sendable {
  public var prompt: String
  public var reply: String
  public var calls: [ToolCallRecord]
  /// Model requests the turn took.
  public var steps: Int
  /// Wall time of `respond`, every tool round included.
  public var latency: Duration
  public var tokens: TokenCount
  /// What OpenRouter reported for the turn, every tool round included.
  public var cost: Double?
  /// Set when `respond` threw.
  public var error: String?
  public var failures: [String]
}

public struct ScenarioResult: Sendable {
  public var scenario: Scenario
  public var run: Int
  public var turns: [TurnResult]
  /// Set when the error means no further request can succeed (key, credits).
  public var fatal: Bool

  public var passed: Bool { !turns.isEmpty && turns.allSatisfy { $0.failures.isEmpty } }
  public var failures: [String] { turns.flatMap(\.failures) }
  public var tokens: TokenCount { turns.map(\.tokens).reduce(TokenCount(), +) }
  /// `nil` when OpenRouter reported no cost for any turn.
  public var cost: Double? {
    let costs = turns.compactMap(\.cost)
    return costs.isEmpty ? nil : costs.reduce(0, +)
  }
}

/// Runs scenarios the way an app runs a conversation: one session per
/// conversation over one long-lived model value, the conversation's id in
/// every request's metadata.
public struct BenchmarkRunner: Sendable {
  public let model: OpenRouterLanguageModel
  public let store: ConversationRoles
  /// Off: the conversation registers no roles, so the policy changes nothing.
  public let usesStepPolicy: Bool
  public let maxSteps: Int

  /// - Parameters:
  ///   - model: Built with `requestOptions.stepPolicy` = `StepRules.policy(roles: store)`.
  public init(
    model: OpenRouterLanguageModel,
    store: ConversationRoles,
    usesStepPolicy: Bool = true,
    maxSteps: Int = 8
  ) {
    self.model = model
    self.store = store
    self.usesStepPolicy = usesStepPolicy
    self.maxSteps = maxSteps
  }

  /// The model value an app would create once, at start-up.
  public static func model(
    id: String,
    apiKey: String,
    policy: OpenRouterStepPolicy
  ) -> OpenRouterLanguageModel {
    OpenRouterLanguageModel(
      name: id,
      auth: .apiKey(apiKey),
      requestOptions: OpenRouterRequestOptions(promptCaching: .automatic, stepPolicy: policy)
    )
  }

  public func run(_ scenario: Scenario, run: Int) async -> ScenarioResult {
    let conversation = "bench-\(scenario.name)-\(run)-\(UUID().uuidString.prefix(8))"
    let roles = Toolbox.roles(maxSteps: maxSteps)
    if usesStepPolicy { store.register(conversation, roles) }
    defer { store.remove(conversation) }

    let world = World(fixture: scenario.fixture)
    let session = LanguageModelSession(
      model: model,
      tools: Toolbox.tools(in: world),
      instructions: Toolbox.instructions
    )
    // Every request of the conversation carries its id: the policy reads its
    // roles by it, and OpenRouter keeps the conversation on one provider so
    // the prompt cache is reused.
    let metadata: [String: any ConvertibleToGeneratedContent] = [
      StepRules.conversationKey: conversation,
      OpenRouterRequestMetadata.sessionID: conversation,
    ]

    var turns: [TurnResult] = []
    var fatal = false
    for turn in scenario.turns {
      let firstEntry = session.transcript.count
      let usageBefore = session.usage
      let clock = ContinuousClock()
      let start = clock.now
      var reply = ""
      var cost: Double?
      var error: String?
      do {
        let response = try await session.respond(to: turn.prompt, metadata: metadata)
        reply = response.content
        cost = OpenRouterUsageMetadata.costOfTurn(from: response.usage)
      } catch let thrown {
        error = Self.describe(thrown)
        fatal = Self.isFatal(thrown)
      }
      let latency = start.duration(to: clock.now)
      let usage = session.usage
      let trace = Checker.trace(Array(session.transcript).dropFirst(firstEntry))

      var failures: [String] = []
      if let error {
        failures.append("error: \(error)")
      } else {
        failures = Checker.failures(of: turn.expect, calls: trace.calls, reply: reply, roles: roles)
      }
      turns.append(
        TurnResult(
          prompt: turn.prompt, reply: reply, calls: trace.calls, steps: trace.steps, latency: latency,
          tokens: TokenCount(
            input: usage.input.totalTokenCount - usageBefore.input.totalTokenCount,
            cachedInput: usage.input.cachedTokenCount - usageBefore.input.cachedTokenCount,
            output: usage.output.totalTokenCount - usageBefore.output.totalTokenCount),
          cost: cost, error: error, failures: failures))
      // A later turn builds on this one.
      if error != nil { break }
    }
    return ScenarioResult(scenario: scenario, run: run, turns: turns, fatal: fatal)
  }

  /// A short description that never includes request headers.
  static func describe(_ error: any Error) -> String {
    let text: String
    if let error = error as? OpenRouterError {
      text = error.errorDescription ?? "\(error)"
    } else if let error = error as? LanguageModelError {
      let status = error.openRouterStatusCode.map { " (HTTP \($0))" } ?? ""
      text = "\(type(of: error))\(status): \(error.localizedDescription)"
    } else {
      text = "\(type(of: error)): \(error.localizedDescription)"
    }
    return text.count > 200 ? String(text.prefix(200)) + "…" : text
  }

  /// A rejected key or no credits: every further request fails the same way.
  static func isFatal(_ error: any Error) -> Bool {
    let underlying = (error as? OpenRouterError) ?? (error as? LanguageModelError)?.openRouterError
    switch underlying {
    case .some(.missingOrInvalidCredential), .some(.insufficientCredits): return true
    default: return false
    }
  }
}
