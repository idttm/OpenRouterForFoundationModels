import Foundation
import FoundationModels
import SwiftUI
import OpenRouterForFoundationModels

/// One-button / multi-select smoke tests for package surface area.
struct FrameworkTestLabView: View {
  @Environment(DemoEnvironment.self) private var env
  @State private var runner = FrameworkTestRunner()
  @State private var selected: Set<FrameworkTestID> = Set(FrameworkTestID.allCases)

  var body: some View {
    List {
      Section {
        Text("Runs live checks against OpenRouter using your Settings credentials. Failed steps show errors; nothing is uploaded except your normal API traffic.")
          .font(.footnote)
          .foregroundStyle(.secondary)
      }

      Section("Select tests") {
        ForEach(FrameworkTestID.allCases) { id in
          Toggle(isOn: Binding(
            get: { selected.contains(id) },
            set: { on in
              if on { selected.insert(id) } else { selected.remove(id) }
            }
          )) {
            VStack(alignment: .leading, spacing: 2) {
              Text(id.title)
              Text(id.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
          }
        }
        HStack {
          Button("All") { selected = Set(FrameworkTestID.allCases) }
          Button("None") { selected = [] }
        }
        .font(.subheadline.weight(.semibold))
      }

      Section {
        Button {
          Task { await runner.run(ids: Array(selected), env: env) }
        } label: {
          if runner.isRunning {
            Label("Running…", systemImage: "hourglass")
          } else {
            Label("Run selected (\(selected.count))", systemImage: "play.fill")
          }
        }
        .disabled(runner.isRunning || selected.isEmpty || !env.settings.hasCredential)

        Button {
          Task { await runner.run(ids: FrameworkTestID.allCases, env: env) }
        } label: {
          Label("Run all tests", systemImage: "play.circle.fill")
        }
        .disabled(runner.isRunning || !env.settings.hasCredential)
      }

      if !env.settings.hasCredential {
        Section {
          EmptyCredentialView { env.selectedTab = .settings }
            .listRowBackground(Color.clear)
        }
      }

      if !runner.results.isEmpty {
        Section("Results") {
          ForEach(runner.results) { result in
            HStack(alignment: .top, spacing: 10) {
              Image(systemName: result.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(result.ok ? .green : .red)
              VStack(alignment: .leading, spacing: 4) {
                Text(result.id.title)
                  .font(.subheadline.weight(.semibold))
                Text(result.detail)
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .textSelection(.enabled)
                if let ms = result.durationMS {
                  Text("\(ms) ms")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                }
              }
            }
            .padding(.vertical, 2)
          }
        }
      }
    }
    .navigationTitle("Framework tests")
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button("Clear") { runner.clear() }
          .disabled(runner.isRunning || runner.results.isEmpty)
      }
    }
  }
}

// MARK: - Test IDs

enum FrameworkTestID: String, CaseIterable, Identifiable, Hashable {
  case authConfigured
  case catalogRefresh
  case freeFilter
  case resolveModel
  case uiConfiguration
  case buildLanguageModel
  case streamingChat
  case nonStreamingChat
  case guidedGeneration
  case clientTools
  case providerAndPlugins

  var id: String { rawValue }

  var title: String {
    switch self {
    case .authConfigured: "Auth configured"
    case .catalogRefresh: "Catalog refresh"
    case .freeFilter: "Free model filter"
    case .resolveModel: "Resolve model id"
    case .uiConfiguration: "UI configuration"
    case .buildLanguageModel: "Build LanguageModel"
    case .streamingChat: "Streaming chat"
    case .nonStreamingChat: "Non-streaming chat"
    case .guidedGeneration: "Guided generation"
    case .clientTools: "Client tools"
    case .providerAndPlugins: "Provider + plugins wire-up"
    }
  }

  var subtitle: String {
    switch self {
    case .authConfigured: "API key or proxy URL present"
    case .catalogRefresh: "GET /models via OpenRouterModelCatalog"
    case .freeFilter: "ModelUseCase.freeChat / freeAgent"
    case .resolveModel: "resolve(id:) for selected or free model"
    case .uiConfiguration: "Badges / efforts from catalog"
    case .buildLanguageModel: "OpenRouterLanguageModel from settings"
    case .streamingChat: "streamResponse one short turn"
    case .nonStreamingChat: "respond(to:) one short turn"
    case .guidedGeneration: "@Generable TripPlan"
    case .clientTools: "ClockTool via session tools"
    case .providerAndPlugins: "Construct model with prefs/plugins"
    }
  }
}

// MARK: - Runner

@Observable
@MainActor
final class FrameworkTestRunner {
  struct Result: Identifiable {
    let id: FrameworkTestID
    let ok: Bool
    let detail: String
    let durationMS: Int?
  }

  private(set) var results: [Result] = []
  private(set) var isRunning = false

  func clear() { results = [] }

  func run(ids: [FrameworkTestID], env: DemoEnvironment) async {
    guard !isRunning else { return }
    isRunning = true
    results = []
    defer { isRunning = false }

    let ordered = FrameworkTestID.allCases.filter { ids.contains($0) }
    for id in ordered {
      let start = Date()
      let outcome: (Bool, String)
      do {
        outcome = try await execute(id, env: env)
      } catch {
        outcome = (false, ModelFactory.formatError(error))
      }
      let ms = Int(Date().timeIntervalSince(start) * 1000)
      results.append(Result(id: id, ok: outcome.0, detail: outcome.1, durationMS: ms))
    }
  }

  private func execute(_ id: FrameworkTestID, env: DemoEnvironment) async throws -> (Bool, String) {
    switch id {
    case .authConfigured:
      guard env.settings.hasCredential else {
        return (false, "No credential — add API key or proxy in Settings.")
      }
      let mode = try env.settings.authMode()
      return (true, String(describing: mode))

    case .catalogRefresh:
      await env.rebuildCatalog()
      await env.refreshCatalog(force: true)
      let n = env.catalogModels.count
      guard n > 0 else { return (false, env.lastError ?? "Empty catalog") }
      return (true, "Loaded \(n) models")

    case .freeFilter:
      if env.catalogModels.isEmpty {
        await env.refreshCatalog(force: true)
      }
      let free = await env.models(for: .freeChat)
      let agents = await env.models(for: .freeAgent)
      return (true, "freeChat=\(free.count), freeAgent=\(agents.count)")

    case .resolveModel:
      if env.catalogModels.isEmpty { await env.refreshCatalog(force: true) }
      let idToResolve = env.settings.selectedModel?.id
        ?? env.catalogModels.first(where: \.isFree)?.id
        ?? "openrouter/auto"
      env.settings.handTypedModelID = idToResolve
      guard let resolved = await env.resolveHandTyped() else {
        return (false, "resolve returned nil for \(idToResolve)")
      }
      return (
        true,
        "\(resolved.id) catalog=\(resolved.isCatalogBacked) free=\(resolved.isFree) tools=\(resolved.uiConfiguration.supportsTools)"
      )

    case .uiConfiguration:
      let model = env.settings.activeModel
      let ui = model.uiConfiguration
      return (
        true,
        "labels=\(ui.featureLabels.joined(separator: ",")) efforts=\(ui.effortOptions.map(\.rawValue).joined(separator: ","))"
      )

    case .buildLanguageModel:
      let lm = try ModelFactory.makeLanguageModel(from: env.settings)
      return (true, "model=\(lm.model.id) base=\(lm.baseURL.host ?? "?")")

    case .streamingChat:
      let session = try ModelFactory.makeSession(
        settings: env.settings,
        tools: [],
        instructions: "Reply with exactly one short word."
      )
      var text = ""
      for try await partial in session.streamResponse(to: "Say hi") {
        text = partial.content
      }
      guard !text.isEmpty else { return (false, "Empty stream") }
      return (true, String(text.prefix(120)))

    case .nonStreamingChat:
      let session = try ModelFactory.makeSession(
        settings: env.settings,
        tools: [],
        instructions: "Reply with exactly one short word."
      )
      let response = try await session.respond(to: "Ping")
      return (true, String(response.content.prefix(120)))

    case .guidedGeneration:
      let session = try ModelFactory.makeSession(
        settings: env.settings,
        tools: [],
        instructions: "Return structured trip data only."
      )
      let response = try await session.respond(
        to: "Plan a 2-day trip to Paris under $100/day.",
        generating: TripPlan.self
      )
      return (
        true,
        "\(response.content.destination), \(response.content.days)d, $\(response.content.dailyBudgetUSD)"
      )

    case .clientTools:
      if env.catalogModels.isEmpty { await env.refreshCatalog(force: true) }
      let agents = await env.models(for: .freeAgent)
      let model = agents.first ?? env.settings.activeModel
      guard model.uiConfiguration.supportsTools else {
        return (false, "No tool-capable model in catalog (freeAgent empty / selection lacks tools)")
      }
      let previousTools = env.settings.enableClientTools
      env.settings.enableClientTools = true
      defer { env.settings.enableClientTools = previousTools }
      let session = try ModelFactory.makeSession(
        settings: env.settings,
        model: model,
        tools: [ClockTool()],
        instructions: "Call current_time if needed, then answer briefly."
      )
      let response = try await session.respond(to: "What time is it in UTC? Use the tool.")
      return (true, String(response.content.prefix(160)))

    case .providerAndPlugins:
      // Build with explicit provider + web plugin without requiring a network call.
      let auth = try env.settings.authMode()
      let base = try env.settings.baseURL()
      let lm = OpenRouterLanguageModel(
        catalogModel: env.settings.activeModel,
        auth: auth,
        reasoning: env.settings.effort.reasoning,
        applySuggestedReasoning: env.settings.effort.reasoning == nil,
        fallbackModels: env.settings.fallbackModels(),
        provider: ProviderPreferences(zdr: true, sort: .throughput),
        plugins: [.web(maxResults: 3)],
        appAttribution: ModelFactory.appAttribution,
        baseURL: base
      )
      return (
        true,
        "plugins=\(lm.plugins.map(\.id).joined(separator: ",")) provider.sort=throughput zdr=true"
      )
    }
  }
}
