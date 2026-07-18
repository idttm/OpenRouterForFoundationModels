import FoundationModels
import SwiftUI
import OpenRouterForFoundationModels

// MARK: - Session property for profile switching (Apple Dynamic Profiles)

enum AssistantMode: String, Sendable, CaseIterable, Identifiable {
  case local
  case freeAgent
  case paidDeep
  var id: String { rawValue }

  var title: String {
    switch self {
    case .local: "Local (on-device)"
    case .freeAgent: "Free agent (OpenRouter)"
    case .paidDeep: "Paid deep (OpenRouter)"
    }
  }
}

/// Explicit key (more reliable across Xcode 27 betas than `@SessionPropertyEntry`).
/// BETA: recheck SessionPropertyKey / DynamicProfile when upgrading Xcode 27.
private enum AssistantModeKey: SessionPropertyKey {
  static var defaultValue: AssistantMode { .freeAgent }
}

extension SessionPropertyValues {
  var assistantMode: AssistantMode {
    get { self[AssistantModeKey.self] }
    set { self[AssistantModeKey.self] = newValue }
  }
}

/// Dynamic Profiles demo — one session, switch model/instructions via session property.
///
/// Apple owns Profile / DynamicProfile; this package only supplies `OpenRouterLanguageModel`.
/// See Docs/DynamicProfiles.md.
struct ProfilesView: View {
  @Environment(DemoEnvironment.self) private var env
  @State private var mode: AssistantMode = .freeAgent
  @State private var paidModelID = "anthropic/claude-sonnet-5"
  @State private var prompt = "Summarize why multi-profile assistants are useful in one sentence."
  @State private var output = ""
  @State private var isRunning = false
  @State private var errorText: String?
  @State private var note =
    "Profiles use LanguageModelSession(profile:). Activation is driven by SessionPropertyValues.assistantMode."

  var body: some View {
    Form {
      Section("BETA — Foundation Models Profiles") {
        Text(
          "API names can shift across Xcode 27 betas. If this tab fails to compile after an SDK update, see Docs/MAINTENANCE.md."
        )
        .font(.caption)
        .foregroundStyle(.secondary)
      }

      Section("Active profile") {
        Picker("Mode", selection: $mode) {
          ForEach(AssistantMode.allCases) { m in
            Text(m.title).tag(m)
          }
        }
        .pickerStyle(.inline)
        TextField("Paid model id", text: $paidModelID)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .font(.body.monospaced())
          .disabled(mode != .paidDeep)
      }

      Section("Prompt") {
        TextField("Prompt", text: $prompt, axis: .vertical)
          .lineLimit(2...5)
        Button(isRunning ? "Running…" : "Respond with profile") {
          Task { await run() }
        }
        .disabled(isRunning || (mode != .local && !env.settings.hasCredential))
      }

      if let errorText {
        Section("Error") {
          Text(errorText).font(.caption).foregroundStyle(.red)
        }
      }

      Section("Response") {
        Text(output.isEmpty ? "—" : output)
          .textSelection(.enabled)
      }

      Section("Notes") {
        Text(note)
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }
    .navigationTitle("Profiles")
  }

  private func run() async {
    isRunning = true
    errorText = nil
    output = ""
    defer { isRunning = false }

    do {
      switch mode {
      case .local:
        // Single-model session for on-device.
        let session = LanguageModelSession(
          model: SystemLanguageModel(),
          tools: [],
          instructions: "You are a fast local assistant. Keep answers very short."
        )
        let response = try await session.respond(to: prompt)
        output = response.content
        note = "Used SystemLanguageModel via LanguageModelSession(model:)."

      case .freeAgent, .paidDeep:
        let freePick = await resolveFreeAgent()
        let freeModel = try ModelFactory.makeLanguageModel(
          from: env.settings,
          model: freePick
        )
        let paidModel = try ModelFactory.makeLanguageModel(
          from: env.settings,
          model: OpenRouterModel(id: paidModelID)
        )

        let profile = DemoAssistantProfiles(
          freeAgent: freeModel,
          paidDeep: paidModel,
          tools: env.settings.enableClientTools && freePick.uiConfiguration.supportsTools
            ? SampleTools.all()
            : []
        )
        let session = LanguageModelSession(profile: profile)
        session.properties.assistantMode = mode
        let response = try await session.respond(to: prompt)
        output = response.content
        note =
          "Used Dynamic Profile with SessionProperty assistantMode=\(mode.rawValue). Transcript can continue if you switch mode before the next turn."
      }
    } catch {
      errorText = ModelFactory.formatError(error)
    }
  }

  private func resolveFreeAgent() async -> OpenRouterModel {
    if let selected = env.settings.selectedModel, selected.uiConfiguration.supportsTools {
      return selected
    }
    let agents = await env.models(for: .freeAgent)
    if let first = agents.first { return first }
    return await env.resolveHandTyped()
      ?? OpenRouterModel(id: env.settings.handTypedModelID)
  }
}

/// Multi-role profile tree. Conditional body re-evaluates when `assistantMode` changes.
///
/// BETA: recheck Profile / DynamicProfile / SessionPropertyKey each Xcode 27 drop.
struct DemoAssistantProfiles: LanguageModelSession.DynamicProfile {
  let freeAgent: OpenRouterLanguageModel
  let paidDeep: OpenRouterLanguageModel
  let tools: [any Tool]

  @SessionProperty(\.assistantMode) var mode

  var body: some LanguageModelSession.DynamicProfile {
    if mode == .paidDeep {
      LanguageModelSession.Profile {
        Instructions(
          """
          You are a careful analyst on a paid OpenRouter model. Prefer accuracy.
          """
        )
        tools
      }
      .model(paidDeep)
      .reasoningLevel(.deep)
      .toolCallingMode(tools.isEmpty ? .disallowed : .allowed)
    } else {
      LanguageModelSession.Profile {
        Instructions(
          """
          You are a free-tier OpenRouter agent. Prefer concise answers. Use tools when helpful.
          """
        )
        tools
      }
      .model(freeAgent)
      .toolCallingMode(tools.isEmpty ? .disallowed : .allowed)
    }
  }
}
