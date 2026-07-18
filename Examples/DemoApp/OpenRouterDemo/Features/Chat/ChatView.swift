import FoundationModels
import SwiftUI
import OpenRouterForFoundationModels

/// Working chat: solid layout + resolve model before send + resilient session.
struct ChatView: View {
  @Environment(DemoEnvironment.self) private var env
  @State private var vm = ChatViewModel()
  @State private var draft = ""
  @State private var focusToken = 0
  @State private var showComposerMenu = false

  private let suggestions = [
    "Say hello in one short sentence.",
    "What can you do in two sentences?",
    "Explain OpenRouter free models simply.",
  ]

  var body: some View {
    VStack(spacing: 0) {
      header
      Divider()
      transcript
    }
    .background(Color(.systemGroupedBackground))
    .safeAreaInset(edge: .bottom, spacing: 0) {
      VStack(spacing: 0) {
        if let err = vm.errorText {
          errorBanner(err)
        }
        ChatComposerBar(
          text: $draft,
          isStreaming: vm.isStreaming,
          isEnabled: env.settings.hasCredential,
          focusToken: $focusToken,
          onSend: { Task { await send() } },
          onStop: { vm.stop() },
          onPlus: { showComposerMenu = true }
        )
      }
    }
    .navigationTitle("Chat")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button("Clear") {
          vm.clear()
        }
        .disabled(vm.isStreaming || vm.messages.isEmpty)
      }
    }
    .confirmationDialog("More", isPresented: $showComposerMenu, titleVisibility: .hidden) {
      Button("Open Catalog") { env.selectedTab = .catalog }
      Button("Open Settings") { env.selectedTab = .settings }
      Button("Cancel", role: .cancel) {}
    }
  }

  // MARK: Header

  private var header: some View {
    @Bindable var settings = env.settings
    let model = settings.activeModel
    let ui = model.uiConfiguration

    return VStack(alignment: .leading, spacing: 8) {
      if settings.shouldShowDevKeyBanner {
        StatusBanner(
          kind: .warning,
          title: "Dev API key",
          message: "Don’t ship keys. Prefer Proxied auth.",
          dismissTitle: "Dismiss"
        ) {
          settings.dismissDevKeyBanner()
        }
      }

      HStack(alignment: .center, spacing: 8) {
        VStack(alignment: .leading, spacing: 2) {
          Text(model.id)
            .font(.caption.monospaced())
            .lineLimit(2)
            .textSelection(.enabled)
          if !model.isCatalogBacked {
            Text("Not resolved — will resolve on send")
              .font(.caption2)
              .foregroundStyle(.orange)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        if ui.isFree || model.id.hasSuffix(":free") {
          Text("FREE")
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.green.opacity(0.15), in: Capsule())
            .foregroundStyle(.green)
        }
      }

      if !ui.featureLabels.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 6) {
            ForEach(ui.featureLabels, id: \.self) { label in
              Text(label)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.secondary.opacity(0.12), in: Capsule())
            }
          }
        }
      }

      HStack(spacing: 8) {
        Text("Effort")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
        Picker(
          "Effort",
          selection: Binding(
            get: { settings.effort },
            set: {
              settings.effort = $0
              settings.persistNonSecrets()
            }
          )
        ) {
          ForEach(effortChoices(ui)) { choice in
            Text(choice.chatLabel).tag(choice)
          }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        Spacer(minLength: 0)
        Button {
          env.selectedTab = .catalog
        } label: {
          Text("Change model")
            .font(.caption.weight(.semibold))
        }
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .background(Color(.systemBackground))
  }

  private func effortChoices(_ ui: ModelUIConfiguration) -> [DemoSettings.EffortChoice] {
    var list: [DemoSettings.EffortChoice] = [.modelSuggested]
    let catalog = ui.effortOptions.compactMap { DemoSettings.EffortChoice(rawValue: $0.rawValue) }
    list.append(contentsOf: catalog.isEmpty ? [.high, .medium, .low, .none] : catalog)
    if !list.contains(.disabled) { list.append(.disabled) }
    var seen = Set<String>()
    return list.filter { seen.insert($0.id).inserted }
  }

  // MARK: Transcript

  private var transcript: some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 12) {
          if !env.settings.hasCredential {
            EmptyCredentialView { env.selectedTab = .settings }
              .frame(maxWidth: .infinity)
              .padding(.top, 40)
          } else if vm.messages.isEmpty {
            emptyState
          } else {
            ForEach(vm.messages) { message in
              MessageBubble(
                message: message,
                isStreaming: vm.isStreaming
                  && message.id == vm.messages.last?.id
                  && message.role == .assistant
              )
              .id(message.id)
            }
          }
          Color.clear.frame(height: 8).id("bottom")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .scrollDismissesKeyboard(.interactively)
      .onChange(of: vm.messages.count) { _, _ in
        withAnimation(.easeOut(duration: 0.15)) {
          proxy.scrollTo("bottom", anchor: .bottom)
        }
      }
      .onChange(of: vm.messages.last?.text) { _, _ in
        proxy.scrollTo("bottom", anchor: .bottom)
      }
    }
  }

  private var emptyState: some View {
    VStack(spacing: 16) {
      ContentUnavailableView(
        "Start chatting",
        systemImage: "bubble.left.and.bubble.right",
        description: Text("Type below and tap ↑. Drag the list to hide the keyboard.")
      )
      ForEach(suggestions, id: \.self) { tip in
        Button {
          draft = tip
          focusToken += 1
        } label: {
          Text(tip)
            .font(.subheadline)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(
              Color(.secondarySystemBackground),
              in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.top, 16)
  }

  private func errorBanner(_ message: String) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .top, spacing: 8) {
        Image(systemName: "exclamationmark.triangle.fill")
          .foregroundStyle(.orange)
        Text(message)
          .font(.caption)
          .frame(maxWidth: .infinity, alignment: .leading)
        Button("OK") { vm.errorText = nil }
          .font(.caption.weight(.semibold))
      }
      HStack(spacing: 8) {
        if vm.canRetryLast {
          Button {
            Task { await vm.retry(env: env) }
          } label: {
            Label("Retry", systemImage: "arrow.clockwise")
          }
          .buttonStyle(.bordered)
          .controlSize(.small)
        }
        Button {
          env.selectedTab = .catalog
        } label: {
          Text("Other model")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
      }
    }
    .padding(12)
    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .padding(.horizontal, 12)
    .padding(.top, 6)
  }

  private func send() async {
    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, env.settings.hasCredential, !vm.isStreaming else { return }
    draft = ""
    // Resolve hand-typed / stale models so free ids get real capabilities.
    if env.settings.selectedModel?.isCatalogBacked != true {
      _ = await env.resolveHandTyped()
    }
    await vm.send(prompt: text, env: env)
  }
}

// MARK: - Effort

extension DemoSettings.EffortChoice {
  var chatLabel: String {
    switch self {
    case .modelSuggested: "Suggested"
    case .max: "Max"
    case .xhigh: "XHigh"
    case .high: "High"
    case .medium: "Medium"
    case .low: "Low"
    case .minimal: "Minimal"
    case .none: "None"
    case .disabled: "Off"
    }
  }
}

// MARK: - Bubble

struct MessageBubble: View {
  let message: ChatViewModel.Message
  var isStreaming: Bool = false

  var body: some View {
    HStack(alignment: .top, spacing: 0) {
      if message.role == .user {
        Spacer(minLength: 56)
      }

      VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 4) {
        if message.role == .assistant {
          Text("Assistant")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
        }
        content
          .padding(.horizontal, 14)
          .padding(.vertical, 10)
          .background(
            message.role == .user
              ? Color.accentColor.opacity(0.15)
              : Color(.secondarySystemBackground),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
          )
      }
      .frame(maxWidth: 300, alignment: message.role == .user ? .trailing : .leading)

      if message.role == .assistant {
        Spacer(minLength: 56)
      }
    }
    .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
  }

  @ViewBuilder
  private var content: some View {
    if message.text.isEmpty, isStreaming {
      HStack(spacing: 8) {
        ProgressView()
        Text("Thinking…")
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
    } else {
      Text(message.text)
        .font(.body)
        .foregroundStyle(.primary)
        .multilineTextAlignment(message.role == .user ? .trailing : .leading)
        .textSelection(.enabled)
    }
  }
}

// MARK: - View model

@Observable
@MainActor
final class ChatViewModel {
  struct Message: Identifiable, Equatable {
    enum Role { case user, assistant }
    let id: UUID
    let role: Role
    var text: String

    init(id: UUID = UUID(), role: Role, text: String) {
      self.id = id
      self.role = role
      self.text = text
    }
  }

  private(set) var messages: [Message] = []
  private(set) var isStreaming = false
  var errorText: String?
  private(set) var lastUserPrompt: String?
  private var streamTask: Task<Void, Never>?
  /// Owns the active stream so stop/clear cannot corrupt a newer send.
  private var streamGeneration = UUID()

  var canRetryLast: Bool { lastUserPrompt != nil && !isStreaming }

  func clear() {
    let gen = streamGeneration
    streamTask?.cancel()
    streamTask = nil
    isStreaming = false
    streamGeneration = UUID()
    // Bump generation so a late cancelled task never writes.
    _ = gen
    messages = []
    errorText = nil
    lastUserPrompt = nil
  }

  func stop() {
    streamTask?.cancel()
    // Do not nil streamTask here — let the task defer clear only if it still owns generation.
    isStreaming = false
  }

  func retry(env: DemoEnvironment) async {
    guard let prompt = lastUserPrompt else { return }
    if messages.count >= 2 {
      messages.removeLast(2)
    }
    await send(prompt: prompt, env: env)
  }

  func send(prompt: String, env: DemoEnvironment) async {
    let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }

    // Cancel any prior stream and claim a new generation.
    streamTask?.cancel()
    let generation = UUID()
    streamGeneration = generation

    errorText = nil
    lastUserPrompt = trimmed
    messages.append(Message(role: .user, text: trimmed))
    let assistantID = UUID()
    messages.append(Message(id: assistantID, role: .assistant, text: ""))
    isStreaming = true

    let task = Task { @MainActor in
      defer {
        if self.streamGeneration == generation {
          self.isStreaming = false
          self.streamTask = nil
        }
      }
      do {
        let model = env.settings.activeModel
        let attachTools = env.settings.enableClientTools && model.uiConfiguration.supportsTools
        let tools: [any Tool] = attachTools ? SampleTools.all() : []

        let session = try ModelFactory.makeSession(
          settings: env.settings,
          model: model,
          tools: tools,
          instructions: "You are a helpful assistant. Keep answers concise unless asked otherwise."
        )
        let stream = session.streamResponse(to: trimmed)
        var lastFlush = ContinuousClock.now
        var pending: String?
        for try await partial in stream {
          try Task.checkCancellation()
          guard self.streamGeneration == generation else { return }
          pending = partial.content
          let elapsed = ContinuousClock.now - lastFlush
          // Coalesce UI updates (~40ms) to cut MainActor thrash while streaming.
          if elapsed >= .milliseconds(40) {
            self.applyAssistantText(pending ?? "", id: assistantID)
            pending = nil
            lastFlush = .now
          }
        }
        guard self.streamGeneration == generation else { return }
        if let pending {
          self.applyAssistantText(pending, id: assistantID)
        }
        if let idx = self.messages.firstIndex(where: { $0.id == assistantID }),
          self.messages[idx].text.isEmpty
        {
          self.messages[idx].text = "(empty response)"
        }
      } catch is CancellationError {
        guard self.streamGeneration == generation else { return }
        if let idx = self.messages.firstIndex(where: { $0.id == assistantID }),
          self.messages[idx].text.isEmpty
        {
          self.messages[idx].text = "(cancelled)"
        }
      } catch {
        guard self.streamGeneration == generation else { return }
        self.errorText = ModelFactory.formatError(error)
        if let idx = self.messages.firstIndex(where: { $0.id == assistantID }),
          self.messages[idx].text.isEmpty
        {
          self.messages[idx].text = "Couldn’t complete that request."
        }
      }
    }
    streamTask = task
    await task.value
  }

  private func applyAssistantText(_ text: String, id: UUID) {
    guard let idx = messages.firstIndex(where: { $0.id == id }) else { return }
    if messages[idx].text != text {
      messages[idx].text = text
    }
  }
}
