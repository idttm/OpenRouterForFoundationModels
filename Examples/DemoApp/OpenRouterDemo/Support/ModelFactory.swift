import Foundation
import FoundationModels
import OpenRouterForFoundationModels

/// Builds package models / sessions from shared demo settings.
@MainActor
enum ModelFactory {
  static let appAttribution = AppAttribution(
    referer: "https://github.com/idttm/OpenRouterForFoundationModels",
    title: "OpenRouterDemo"
  )

  static func makeLanguageModel(
    from settings: DemoSettings,
    model: OpenRouterModel? = nil,
    forceToolsOff: Bool = false
  ) throws -> OpenRouterLanguageModel {
    let auth = try settings.authMode()
    let baseURL = try settings.baseURL()
    let catalogModel = model ?? settings.activeModel
    let reasoning = settings.effort.reasoning
    return OpenRouterLanguageModel(
      catalogModel: catalogModel,
      auth: auth,
      reasoning: reasoning,
      applySuggestedReasoning: reasoning == nil,
      fallbackModels: settings.fallbackModels(),
      provider: settings.providerPreferences(),
      plugins: forceToolsOff ? [] : settings.plugins(),
      appAttribution: appAttribution,
      strictCapabilities: settings.strictCapabilities,
      baseURL: baseURL
    )
  }

  static func makeSession(
    settings: DemoSettings,
    model: OpenRouterModel? = nil,
    tools: [any Tool] = [],
    instructions: String? = nil
  ) throws -> LanguageModelSession {
    let languageModel = try makeLanguageModel(from: settings, model: model)
    let resolvedTools: [any Tool]
    if settings.enableClientTools, languageModel.uiConfiguration.supportsTools {
      resolvedTools = tools
    } else {
      resolvedTools = []
    }
    return LanguageModelSession(
      model: languageModel,
      tools: resolvedTools,
      instructions: instructions
    )
  }

  static func formatError(_ error: Error) -> String {
    if error is CancellationError {
      return "Cancelled."
    }
    if let or = error as? OpenRouterError {
      switch or {
      case .http(let status, _) where (500...599).contains(status):
        return "Provider HTTP \(status) (upstream/free-model issue). Retry or pick another model in Catalog."
      case .http(429, _):
        return "Rate limited (HTTP 429). Wait a moment or switch models."
      case .http(402, _), .insufficientCredits:
        return "Insufficient credits. Use a free model or top up OpenRouter."
      case .emptyStream:
        return "Empty model stream. Try again or switch models."
      case .invalidEndpoint(let detail):
        return "Invalid endpoint: \(detail)"
      default:
        return or.errorDescription ?? "OpenRouter error"
      }
    }
    if let catalog = error as? ModelCatalogError {
      return catalog.errorDescription ?? String(describing: catalog)
    }
    if let demo = error as? DemoError {
      return demo.errorDescription ?? String(describing: demo)
    }
    let localized = OpenRouterError.sanitize(error.localizedDescription)
    if localized.localizedCaseInsensitiveContains("sk-or-")
      || localized.localizedCaseInsensitiveContains("bearer ")
      || localized.contains("<redacted")
    {
      return "Request failed (details redacted)."
    }
    return localized
  }
}

