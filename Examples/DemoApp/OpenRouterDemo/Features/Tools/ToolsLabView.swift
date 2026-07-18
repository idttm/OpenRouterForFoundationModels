import FoundationModels
import SwiftUI
import OpenRouterForFoundationModels

/// Proves client-side `Tool` calling through `LanguageModelSession`.
struct ToolsLabView: View {
  @Environment(DemoEnvironment.self) private var env
  @State private var prompt =
    "What time is it in Tokyo? Then compute 19.5 * 3 using the calculator tool."
  @State private var output = ""
  @State private var isRunning = false
  @State private var errorText: String?

  var body: some View {
    Form {
      Section("Model") {
        Text(env.settings.activeModel.id)
          .font(.caption.monospaced())
        let ui = env.settings.activeModel.uiConfiguration
        ModelCapabilityBadges(ui: ui)
        if !ui.supportsTools {
          Text("This model does not advertise tool calling. Pick a free agent model from Catalog.")
            .font(.caption)
            .foregroundStyle(.orange)
        }
      }

      Section("Client tools") {
        LabeledContent("current_time", value: "ClockTool")
        LabeledContent("calculator", value: "CalculatorTool")
        Text("Tools run on-device. OpenRouter plugins (web, file-parser) are separate — configure under Advanced.")
          .font(.caption)
          .foregroundStyle(.secondary)
      }

      Section("Prompt") {
        TextField("Prompt", text: $prompt, axis: .vertical)
          .lineLimit(3...8)
        Button(isRunning ? "Running…" : "Run with tools") {
          Task { await run() }
        }
        .disabled(isRunning || !env.settings.hasCredential)
      }

      if let errorText {
        Section("Error") {
          Text(errorText).foregroundStyle(.red).font(.caption)
        }
      }

      Section("Response") {
        Text(output.isEmpty ? "—" : output)
          .textSelection(.enabled)
          .font(.body)
      }
    }
    .navigationTitle("Tools")
  }

  private func run() async {
    isRunning = true
    errorText = nil
    output = ""
    defer { isRunning = false }
    do {
      guard env.settings.activeModel.uiConfiguration.supportsTools else {
        throw OpenRouterError.unsupportedCapability(
          "Selected model does not advertise tools. Resolve a freeAgent model first."
        )
      }
      // Force tools on for this lab regardless of the global toggle.
      let previous = env.settings.enableClientTools
      env.settings.enableClientTools = true
      defer { env.settings.enableClientTools = previous }

      let session = try ModelFactory.makeSession(
        settings: env.settings,
        tools: SampleTools.all(),
        instructions: """
          You must use tools when they help answer the question. \
          Call current_time and/or calculator as needed, then give a short final answer.
          """
      )
      let response = try await session.respond(to: prompt)
      output = response.content
    } catch {
      errorText = ModelFactory.formatError(error)
    }
  }
}
