import SwiftUI
import OpenRouterForFoundationModels

struct CatalogView: View {
  @Environment(DemoEnvironment.self) private var env
  @State private var query = ""
  @State private var freeOnly = true
  @State private var useCase: UseCaseChip = .freeChat
  @State private var displayed: [OpenRouterModel] = []
  @State private var resolveDraft = ""

  enum UseCaseChip: String, CaseIterable, Identifiable {
    case all = "All"
    case freeChat = "Free chat"
    case freeAgent = "Free agent"
    case freeReasoning = "Reasoning"
    case freeMultimodal = "Multi"
    case freeStructured = "JSON"
    case freeFiles = "Files"
    var id: String { rawValue }

    var modelUseCase: ModelUseCase? {
      switch self {
      case .all: nil
      case .freeChat: .freeChat
      case .freeAgent: .freeAgent
      case .freeReasoning: .freeReasoning
      case .freeMultimodal: .freeMultimodal
      case .freeStructured: .freeStructured
      case .freeFiles: .freeFiles
      }
    }
  }

  var body: some View {
    List {
      if env.settings.shouldShowDevKeyBanner {
        Section {
          StatusBanner(
            kind: .warning,
            title: "Dev API key in use",
            message: "Do not ship keys in production builds.",
            dismissTitle: "Dismiss"
          ) {
            env.settings.dismissDevKeyBanner()
          }
          .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
          .listRowBackground(Color.clear)
        }
      }

      Section {
        if !env.settings.hasCredential {
          EmptyCredentialView { env.selectedTab = .settings }
            .listRowBackground(Color.clear)
        } else {
          HStack {
            Button {
              Task { await env.refreshCatalog(force: true); await reload() }
            } label: {
              if env.isRefreshing {
                Label("Refreshing…", systemImage: "arrow.clockwise")
              } else {
                Label("Refresh", systemImage: "arrow.clockwise")
              }
            }
            .disabled(env.isRefreshing)
            Spacer()
            if let last = env.lastRefresh {
              Text(last, style: .time)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
          }
          Text("\(displayed.count) shown · \(env.catalogModels.count) cached")
            .font(.caption)
            .foregroundStyle(.secondary)
          if let err = env.lastError {
            Text(err).font(.caption).foregroundStyle(.red)
          }
        }
      }

      Section("Use case") {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            ForEach(UseCaseChip.allCases) { chip in
              Button {
                useCase = chip
              } label: {
                Text(chip.rawValue)
                  .font(.subheadline.weight(useCase == chip ? .semibold : .regular))
                  .padding(.horizontal, 12)
                  .padding(.vertical, 8)
                  .background(
                    useCase == chip ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.1),
                    in: Capsule()
                  )
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.vertical, 4)
        }
        if useCase == .all {
          Toggle("Free only", isOn: $freeOnly)
        }
      }
      .onChange(of: useCase) { _, _ in scheduleReload() }
      .onChange(of: freeOnly) { _, _ in scheduleReload() }

      Section {
        HStack {
          TextField("provider/model:free", text: $resolveDraft)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .font(.body.monospaced())
          Button("Resolve") {
            env.settings.handTypedModelID = resolveDraft
            Task {
              _ = await env.resolveHandTyped()
              await reload()
            }
          }
          .disabled(resolveDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      } header: {
        Text("Resolve id")
      } footer: {
        Text("Resolve hand-typed ids so tools and reasoning claims match the catalog.")
      }

      Section("Models") {
        if displayed.isEmpty {
          ContentUnavailableView(
            "No models",
            systemImage: "tray",
            description: Text(
              env.settings.hasCredential
                ? "Refresh the catalog or widen filters."
                : "Add credentials in Settings first."
            )
          )
        } else {
          ForEach(displayed, id: \.id) { model in
            modelRow(model)
          }
        }
      }
    }
    .navigationTitle("Catalog")
    .searchable(text: $query, prompt: "Search id or name")
    .onChange(of: query) { _, _ in scheduleReload() }
    .refreshable {
      await env.refreshCatalog(force: true)
      await reload()
    }
    .toolbar {
      if env.settings.selectedModel != nil {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Chat") {
            env.openChat()
          }
        }
      }
    }
    .task {
      if env.catalogModels.isEmpty, env.settings.hasCredential {
        await env.refreshCatalog()
      }
      await reload()
    }
  }

  @ViewBuilder
  private func modelRow(_ model: OpenRouterModel) -> some View {
    let selected = env.settings.selectedModel?.id == model.id
    VStack(alignment: .leading, spacing: 8) {
      Button {
        env.settings.selectedModel = model
        env.settings.handTypedModelID = model.id
        env.settings.persistNonSecrets()
      } label: {
        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Text(model.name)
              .font(.headline)
              .foregroundStyle(.primary)
            Spacer()
            if selected {
              Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.tint)
                .accessibilityLabel("Selected")
            }
          }
          Text(model.id)
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
          ModelCapabilityBadges(ui: model.uiConfiguration)
          if let ctx = model.contextLength {
            Text("Context \(ctx)")
              .font(.caption2)
              .foregroundStyle(.secondary)
          }
        }
      }
      .buttonStyle(.plain)

      if selected {
        Button {
          env.openChat(with: model)
        } label: {
          Label("Open Chat", systemImage: "bubble.left.and.bubble.right")
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
      }
    }
    .padding(.vertical, 4)
  }

  private func scheduleReload() {
    env.scheduleFilter(
      query: query,
      freeOnly: freeOnly,
      useCase: useCase.modelUseCase
    ) { list in
      displayed = list
    }
  }

  private func reload() async {
    displayed = await env.filteredModels(
      query: query,
      freeOnly: freeOnly,
      useCase: useCase.modelUseCase
    )
  }
}
