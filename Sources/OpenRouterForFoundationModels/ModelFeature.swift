import Foundation

// MARK: - Features (what a model can do)

/// Discrete capabilities exposed by a catalog model. Drive pickers, toggles,
/// and session configuration dynamically instead of hardcoding per-model.
public enum ModelFeature: String, Sendable, Hashable, CaseIterable, Codable {
  /// Client-side / OpenAI-style tool calling (`tools`).
  case toolCalling
  /// `@Generable` / JSON schema structured output.
  case guidedGeneration
  /// Image input.
  case vision
  /// Video input.
  case video
  /// Audio input.
  case audio
  /// Native file modality (PDF etc. as input parts). Distinct from the
  /// OpenRouter `file-parser` plugin, which works as a server-side add-on.
  case fileInput
  /// Reasoning / thinking tokens and effort control.
  case reasoning
  /// Sampling parameters (temperature, top_p, …).
  case sampling
}

// MARK: - Use cases (preset free filters)

/// Common product scenarios for filtering free (or any) models.
///
/// Use with ``OpenRouterModelCatalog/models(for:)`` or ``ModelFilter/for(_:)``.
public enum ModelUseCase: Sendable, Hashable {
  /// Anything free — broad chat / experimentation.
  case freeChat
  /// Free models that accept tools (agent / function calling).
  case freeAgent
  /// Free models with reasoning / effort control.
  case freeReasoning
  /// Free multimodal (image and/or video and/or audio).
  case freeMultimodal
  /// Free models with guided / structured JSON output.
  case freeStructured
  /// Free models that can take native file inputs.
  case freeFiles
  /// Fully custom filter (paid or free).
  case custom(ModelFilter)

  /// Built-in filter for this use case.
  public var filter: ModelFilter {
    switch self {
    case .freeChat:
      return .free
    case .freeAgent:
      return ModelFilter(freeOnly: true, requiresTools: true)
    case .freeReasoning:
      return ModelFilter(freeOnly: true, requiresReasoning: true)
    case .freeMultimodal:
      return ModelFilter(freeOnly: true, requiresAnyFeature: [.vision, .video, .audio])
    case .freeStructured:
      return ModelFilter(freeOnly: true, requiresGuidedGeneration: true)
    case .freeFiles:
      return ModelFilter(freeOnly: true, requiresFileInput: true)
    case .custom(let filter):
      return filter
    }
  }
}

// MARK: - Dynamic UI / session configuration

/// Snapshot of what the app should show and allow for a selected model.
///
/// Built from live catalog data — after the user picks a free model (or any
/// model), feed this into your settings sheet instead of guessing.
public struct ModelUIConfiguration: Sendable, Hashable {
  public var modelID: String
  public var displayName: String
  public var isFree: Bool
  public var contextLength: Int?

  /// Features the model advertises.
  public var available: Set<ModelFeature>
  /// Common features the model lacks (for "not supported" badges).
  public var unavailable: Set<ModelFeature>

  // Reasoning UI
  public var showReasoningControls: Bool
  public var reasoningMandatory: Bool
  public var effortOptions: [OpenRouterReasoning.Effort]
  public var defaultEffort: OpenRouterReasoning.Effort?
  public var supportsReasoningTokenBudget: Bool

  // High-level booleans for simple toggles
  public var supportsTools: Bool
  public var supportsVision: Bool
  public var supportsVideo: Bool
  public var supportsAudio: Bool
  public var supportsFileInput: Bool
  public var supportsGuidedGeneration: Bool

  /// Suggested wire reasoning when the app has no user override.
  public var suggestedReasoning: OpenRouterReasoning?

  /// Human-readable feature chips for a picker row.
  public var featureLabels: [String] {
    ModelFeature.allCases.compactMap { feature in
      available.contains(feature) ? feature.shortLabel : nil
    }
  }

  public func supports(_ feature: ModelFeature) -> Bool {
    available.contains(feature)
  }
}

extension ModelFeature {
  public var shortLabel: String {
    switch self {
    case .toolCalling: "Tools"
    case .guidedGeneration: "JSON"
    case .vision: "Vision"
    case .video: "Video"
    case .audio: "Audio"
    case .fileInput: "Files"
    case .reasoning: "Reasoning"
    case .sampling: "Sampling"
    }
  }
}

// MARK: - Resolve errors

public enum ModelCatalogError: Error, Sendable, Equatable, LocalizedError {
  /// Id not present in the (possibly refreshed) catalog.
  case unknownModel(id: String)
  /// Catalog has not been loaded yet and refresh was not requested.
  case catalogEmpty

  public var errorDescription: String? {
    switch self {
    case .unknownModel(let id):
      return "Unknown OpenRouter model id '\(id)'. Refresh the catalog or check the spelling (free models often end with ':free')."
    case .catalogEmpty:
      return "Model catalog is empty. Call refresh() first."
    }
  }
}
