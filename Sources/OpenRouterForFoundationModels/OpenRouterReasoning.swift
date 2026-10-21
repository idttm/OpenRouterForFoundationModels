import Foundation
import FoundationModels
import OpenRouterAPI

/// App-facing reasoning configuration for OpenRouter models.
public enum OpenRouterReasoning: Sendable, Hashable {
  /// OpenAI-style effort level.
  case effort(Effort)
  /// Anthropic-style token budget (for models with `supportsMaxTokens`).
  case maxTokens(Int)
  /// Enable reasoning with provider defaults.
  case enabled
  /// Disable reasoning (`effort: none`) when the model allows it.
  case disabled

  public enum Effort: String, Sendable, Hashable, CaseIterable, Codable {
    case max
    case xhigh
    case high
    case medium
    case low
    case minimal
    case none
  }
}

/// Resolves the wire `reasoning` object from fixed config, framework hints,
/// and model catalog metadata.
enum ReasoningPolicy {
  static func resolve(
    fixed: OpenRouterReasoning?,
    frameworkLevel: FrameworkReasoningLevel?,
    model: OpenRouterModel,
    strict: Bool
  ) throws -> ReasoningConfig? {
    let requested = fixed.map(Self.requested(from:))
      ?? frameworkLevel.flatMap(Self.requested(from:))
      ?? defaultRequested(for: model)

    guard let requested else { return nil }

    if !model.capabilities.reasoning {
      // Only a fixed `reasoning:` on the model value is a demand. Framework
      // hints (`.reasoningLevel`) and catalog defaults are dropped quietly.
      if strict && requested.force {
        throw ErrorMapper.unsupported(
          .reasoning,
          "\(model.id) does not advertise reasoning support."
        )
      }
      return nil
    }

    return try apply(requested, to: model, strict: strict)
  }

  // MARK: - Framework level (decoupled from Apple type for easier testing)

  enum FrameworkReasoningLevel: Sendable, Equatable {
    case none
    case light
    case moderate
    case deep
    case custom(String)
  }

  private struct Requested: Sendable {
    var effort: OpenRouterReasoning.Effort?
    var maxTokens: Int?
    var enabled: Bool?
    var force: Bool
  }

  private static func requested(from value: OpenRouterReasoning) -> Requested {
    switch value {
    case .effort(let e):
      return Requested(effort: e, maxTokens: nil, enabled: nil, force: true)
    case .maxTokens(let n):
      return Requested(effort: nil, maxTokens: n, enabled: nil, force: true)
    case .enabled:
      return Requested(effort: nil, maxTokens: nil, enabled: true, force: true)
    case .disabled:
      return Requested(effort: OpenRouterReasoning.Effort.none, maxTokens: nil, enabled: false, force: true)
    }
  }

  private static func requested(from level: FrameworkReasoningLevel) -> Requested? {
    switch level {
    case .none: return nil
    case .light: return Requested(effort: .low, maxTokens: nil, enabled: nil, force: false)
    case .moderate: return Requested(effort: .medium, maxTokens: nil, enabled: nil, force: false)
    case .deep: return Requested(effort: .high, maxTokens: nil, enabled: nil, force: false)
    case .custom(let raw):
      if let effort = OpenRouterReasoning.Effort(rawValue: raw) {
        return Requested(effort: effort, maxTokens: nil, enabled: nil, force: false)
      }
      if let n = Int(raw) {
        return Requested(effort: nil, maxTokens: n, enabled: nil, force: false)
      }
      return nil
    }
  }

  private static func defaultRequested(for model: OpenRouterModel) -> Requested? {
    guard let support = model.reasoning else { return nil }
    if support.mandatory {
      return Requested(
        effort: support.defaultEffort ?? .medium,
        maxTokens: nil,
        enabled: true,
        force: false
      )
    }
    if support.defaultEnabled {
      return Requested(
        effort: support.defaultEffort,
        maxTokens: nil,
        enabled: true,
        force: false
      )
    }
    return nil
  }

  private static func apply(
    _ requested: Requested,
    to model: OpenRouterModel,
    strict: Bool
  ) throws -> ReasoningConfig? {
    let support = model.reasoning

    if let maxTokens = requested.maxTokens {
      // Mapping a budget onto an effort-only model is OpenRouter's job.
      return ReasoningConfig(maxTokens: maxTokens, enabled: true)
    }

    if let effort = requested.effort {
      if effort == OpenRouterReasoning.Effort.none, support?.mandatory == true {
        if requested.force && strict {
          throw ErrorMapper.unsupported(
            .reasoning,
            "\(model.id) requires reasoning; cannot disable it."
          )
        }
        let fallback = support?.defaultEffort ?? .medium
        return ReasoningConfig(effort: wire(fallback))
      }

      let clamped = clamp(effort, supported: support?.supportedEfforts)
      if clamped == nil, requested.force, strict, support?.supportedEfforts.isEmpty == false {
        throw ErrorMapper.unsupported(
          .reasoning,
          "\(model.id) does not accept effort '\(effort.rawValue)'."
        )
      }
      if let clamped {
        return ReasoningConfig(effort: wire(clamped))
      }
      // Unknown efforts list — pass through.
      return ReasoningConfig(effort: wire(effort))
    }

    if requested.enabled == true {
      if let defaultEffort = support?.defaultEffort {
        return ReasoningConfig(effort: wire(defaultEffort))
      }
      return ReasoningConfig(enabled: true)
    }

    return nil
  }

  /// Clamp to nearest supported effort (list is highest-first from OpenRouter).
  static func clamp(
    _ effort: OpenRouterReasoning.Effort,
    supported: [OpenRouterReasoning.Effort]?
  ) -> OpenRouterReasoning.Effort? {
    guard let supported, !supported.isEmpty else { return effort }
    if supported.contains(effort) { return effort }

    let order: [OpenRouterReasoning.Effort] = [
      .max, .xhigh, .high, .medium, .low, .minimal, .none,
    ]
    guard let idx = order.firstIndex(of: effort) else { return supported.first }
    // Prefer the closest lower-or-equal effort, else closest higher.
    for i in idx..<order.count {
      if supported.contains(order[i]) { return order[i] }
    }
    for i in stride(from: idx, through: 0, by: -1) {
      if supported.contains(order[i]) { return order[i] }
    }
    return supported.first
  }

  private static func wire(_ effort: OpenRouterReasoning.Effort) -> ReasoningConfig.Effort {
    ReasoningConfig.Effort(rawValue: effort.rawValue) ?? .medium
  }
}
