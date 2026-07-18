import SwiftUI
import OpenRouterForFoundationModels

/// Plugins, provider routing, fallbacks — wire-level OpenRouter options.
struct AdvancedView: View {
  @Environment(DemoEnvironment.self) private var env
  @State private var smokeOutput = ""
  @State private var smokeError: String?
  @State private var isSmoking = false

  var body: some View {
    @Bindable var settings = env.settings
    Form {
      Section {
        Text(
          "These options are attached to each `OpenRouterLanguageModel` instance (not to Apple Dynamic Profiles)."
        )
        .font(.footnote)
        .foregroundStyle(.secondary)
      }

      Section("OpenRouter plugins") {
        Toggle("web", isOn: $settings.enableWebPlugin)
        if settings.enableWebPlugin {
          Stepper("max results: \(settings.webMaxResults)", value: $settings.webMaxResults, in: 1...10)
        }
        Toggle("file-parser", isOn: $settings.enableFileParser)
        Toggle("response-healing", isOn: $settings.enableResponseHealing)
        Toggle("context-compression", isOn: $settings.enableContextCompression)
      }
      .onChange(of: settings.enableWebPlugin) { _, _ in settings.persistNonSecrets() }
      .onChange(of: settings.webMaxResults) { _, _ in settings.persistNonSecrets() }
      .onChange(of: settings.enableFileParser) { _, _ in settings.persistNonSecrets() }
      .onChange(of: settings.enableResponseHealing) { _, _ in settings.persistNonSecrets() }
      .onChange(of: settings.enableContextCompression) { _, _ in settings.persistNonSecrets() }

      Section("Provider preferences") {
        Toggle("Zero data retention (zdr)", isOn: $settings.preferZDR)
        Toggle("Deny data collection", isOn: $settings.denyDataCollection)
        Toggle("Allow fallbacks", isOn: $settings.allowFallbacks)
        Picker("Sort", selection: $settings.providerSort) {
          Text("Default").tag(Optional<ProviderPreferences.Sort>.none)
          Text("price").tag(Optional(ProviderPreferences.Sort.price))
          Text("throughput").tag(Optional(ProviderPreferences.Sort.throughput))
          Text("latency").tag(Optional(ProviderPreferences.Sort.latency))
        }
      }
      .onChange(of: settings.preferZDR) { _, _ in settings.persistNonSecrets() }
      .onChange(of: settings.denyDataCollection) { _, _ in settings.persistNonSecrets() }
      .onChange(of: settings.allowFallbacks) { _, _ in settings.persistNonSecrets() }
      .onChange(of: settings.providerSort) { _, _ in settings.persistNonSecrets() }

      Section("Fallback models") {
        TextField("id1, id2, …", text: $settings.fallbackModelsCSV)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .font(.body.monospaced())
          .onChange(of: settings.fallbackModelsCSV) { _, _ in settings.persistNonSecrets() }
        Text("Comma-separated OpenRouter model ids tried when the primary fails.")
          .font(.caption)
          .foregroundStyle(.secondary)
      }

      Section("Smoke test") {
        Text("Sends one short non-streaming turn with current Advanced settings.")
          .font(.caption)
          .foregroundStyle(.secondary)
        Button(isSmoking ? "Running…" : "Run smoke turn") {
          Task { await smoke() }
        }
        .disabled(isSmoking || !env.settings.hasCredential)
        if let smokeError {
          Text(smokeError).font(.caption).foregroundStyle(.red)
        }
        if !smokeOutput.isEmpty {
          Text(smokeOutput).textSelection(.enabled)
        }
      }

      Section("Active wire summary") {
        LabeledContent("Plugins", value: pluginSummary)
        LabeledContent("Provider", value: providerSummary)
        LabeledContent("Fallbacks", value: settings.fallbackModels().joined(separator: ", ").ifEmpty("—"))
      }
    }
    .navigationTitle("Advanced")
  }

  private var pluginSummary: String {
    let p = env.settings.plugins().map(\.id)
    return p.isEmpty ? "none" : p.joined(separator: ", ")
  }

  private var providerSummary: String {
    guard let p = env.settings.providerPreferences() else { return "default" }
    var parts: [String] = []
    if p.zdr == true { parts.append("zdr") }
    if p.dataCollection == .deny { parts.append("no-collect") }
    if let sort = p.sort { parts.append("sort=\(sort.rawValue)") }
    if p.allowFallbacks == false { parts.append("no-fallback") }
    return parts.isEmpty ? "default" : parts.joined(separator: ", ")
  }

  private func smoke() async {
    isSmoking = true
    smokeError = nil
    smokeOutput = ""
    defer { isSmoking = false }
    do {
      let session = try ModelFactory.makeSession(
        settings: env.settings,
        tools: [],
        instructions: "Reply in one short sentence."
      )
      let response = try await session.respond(to: "Ping — confirm you received this.")
      smokeOutput = response.content
    } catch {
      smokeError = ModelFactory.formatError(error)
    }
  }
}

private extension String {
  func ifEmpty(_ fallback: String) -> String {
    isEmpty ? fallback : self
  }
}
