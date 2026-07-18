import Foundation
import Observation
import OpenRouterForFoundationModels

/// App-wide shared state: settings + live catalog actor.
@Observable
@MainActor
final class DemoEnvironment {
  enum AppTab: Hashable {
    case catalog, chat, labs, matrix, settings
  }

  let settings = DemoSettings()
  var selectedTab: AppTab = .catalog
  private(set) var catalog: OpenRouterModelCatalog?
  private(set) var catalogModels: [OpenRouterModel] = []
  private(set) var isRefreshing = false
  private(set) var lastError: String?
  private(set) var lastRefresh: Date?
  private var searchTask: Task<Void, Never>?

  func bootstrap() async {
    settings.loadFromStorage()
    await rebuildCatalog()
    // Re-resolve persisted model id so Chat is not stuck on unknown caps.
    if settings.hasCredential, catalog != nil {
      _ = await resolveHandTyped()
    }
  }

  func openChat(with model: OpenRouterModel? = nil) {
    if let model {
      settings.selectedModel = model
      settings.handTypedModelID = model.id
      settings.persistNonSecrets()
    }
    selectedTab = .chat
  }

  func rebuildCatalog() async {
    do {
      let auth = try settings.authMode()
      let base = try settings.baseURL()
      catalog = try OpenRouterModelCatalog(auth: auth, baseURL: base)
      lastError = nil
    } catch {
      catalog = nil
      lastError = ModelFactory.formatError(error)
    }
  }

  func refreshCatalog(force: Bool = true) async {
    guard let catalog else {
      await rebuildCatalog()
      guard self.catalog != nil else { return }
      await refreshCatalog(force: force)
      return
    }
    isRefreshing = true
    defer { isRefreshing = false }
    do {
      catalogModels = try await catalog.refresh(force: force)
      lastRefresh = Date()
      lastError = nil
      if let selected = settings.selectedModel,
        let updated = catalogModels.first(where: { $0.id == selected.id })
      {
        settings.selectedModel = updated
      } else if settings.selectedModel == nil {
        _ = await resolveHandTyped()
      }
    } catch {
      lastError = ModelFactory.formatError(error)
    }
  }

  func resolveHandTyped() async -> OpenRouterModel? {
    guard let catalog else { return nil }
    let id = settings.handTypedModelID.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !id.isEmpty else { return nil }
    do {
      let resolved = try await catalog.resolve(id: id)
      settings.selectedModel = resolved
      settings.handTypedModelID = resolved.id
      lastError = nil
      return resolved
    } catch let error as ModelCatalogError {
      // Unknown id → soft model; keep lastError for UI.
      lastError = ModelFactory.formatError(error)
      do {
        let soft = try await catalog.resolveIfPresent(id: id, refreshIfNeeded: false)
        settings.selectedModel = soft
        return soft
      } catch {
        let soft = OpenRouterModel(id: id, capabilities: .unknown, isFree: OpenRouterModel.detectFree(id: id, pricing: nil))
        settings.selectedModel = soft
        return soft
      }
    } catch {
      // Network / HTTP — do not pretend the model is fine.
      lastError = ModelFactory.formatError(error)
      return settings.selectedModel
    }
  }

  func models(for useCase: ModelUseCase) async -> [OpenRouterModel] {
    guard let catalog else { return [] }
    return await catalog.models(for: useCase)
  }

  /// Debounced catalog filter for search UI.
  func scheduleFilter(
    query: String,
    freeOnly: Bool,
    useCase: ModelUseCase?,
    apply: @escaping @MainActor ([OpenRouterModel]) -> Void
  ) {
    searchTask?.cancel()
    searchTask = Task {
      try? await Task.sleep(for: .milliseconds(180))
      guard !Task.isCancelled else { return }
      let list = await filteredModels(query: query, freeOnly: freeOnly, useCase: useCase)
      guard !Task.isCancelled else { return }
      apply(list)
    }
  }

  func filteredModels(
    query: String,
    freeOnly: Bool,
    useCase: ModelUseCase?
  ) async -> [OpenRouterModel] {
    // Prefer local cache when available (avoids actor hop per keystroke).
    if !catalogModels.isEmpty {
      return filterLocal(catalogModels, query: query, freeOnly: freeOnly, useCase: useCase)
    }
    if let useCase {
      var list = await models(for: useCase)
      if !query.isEmpty {
        let q = query.lowercased()
        list = list.filter {
          $0.id.lowercased().contains(q) || $0.name.lowercased().contains(q)
        }
      }
      return list
    }
    guard let catalog else { return [] }
    let filter = ModelFilter(
      query: query.isEmpty ? nil : query,
      freeOnly: freeOnly ? true : nil
    )
    return await catalog.models(matching: filter)
  }

  private func filterLocal(
    _ source: [OpenRouterModel],
    query: String,
    freeOnly: Bool,
    useCase: ModelUseCase?
  ) -> [OpenRouterModel] {
    var list = source
    if let useCase {
      let f = useCase.filter
      list = list.filter { f.matches($0) }
    } else if freeOnly {
      list = list.filter(\.isFree)
    }
    if !query.isEmpty {
      let q = query.lowercased()
      list = list.filter {
        $0.id.lowercased().contains(q) || $0.name.lowercased().contains(q)
      }
    }
    return list
  }
}
