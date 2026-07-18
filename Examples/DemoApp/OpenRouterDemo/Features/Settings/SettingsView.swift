import SwiftUI
import OpenRouterForFoundationModels

struct SettingsView: View {
  @Environment(DemoEnvironment.self) private var env
  @State private var statusMessage: String?
  @State private var showKey = false
  @State private var showProxyToken = false

  var body: some View {
    @Bindable var settings = env.settings
    Form {
      Section {
        Text("iOS 27 only — matches Foundation Models server-side providers.")
          .font(.footnote)
          .foregroundStyle(.secondary)
      }

      if settings.authKind == .apiKey, settings.hasCredential {
        Section {
          StatusBanner(
            kind: .warning,
            title: "Development API key",
            message: "Never ship keys in App Store builds. Prefer Proxied auth with your own relay."
          )
        }
      }

      Section("Account") {
        Picker("Mode", selection: $settings.authKind) {
          ForEach(DemoSettings.AuthKind.allCases) { kind in
            Text(kind.rawValue).tag(kind)
          }
        }
        .onChange(of: settings.authKind) { _, _ in
          settings.persistNonSecrets()
          Task { await env.rebuildCatalog() }
        }

        if settings.authKind == .apiKey {
          HStack {
            Group {
              if showKey {
                TextField("sk-or-…", text: $settings.apiKey)
                  .textInputAutocapitalization(.never)
                  .autocorrectionDisabled()
                  .textContentType(.none)
                  .onSubmit { try? settings.saveAPIKeyToKeychain() }
              } else {
                SecureField("sk-or-…", text: $settings.apiKey)
                  .textContentType(.none)
                  .onSubmit { try? settings.saveAPIKeyToKeychain() }
              }
            }
            .font(.body.monospaced())
            .privacySensitive()
            Button(showKey ? "Hide" : "Show") { showKey.toggle() }
              .font(.caption)
          }
          Button("Save key to Keychain") {
            do {
              try settings.saveAPIKeyToKeychain()
              settings.persistNonSecrets()
              statusMessage = "API key saved to Keychain."
              Task {
                await env.rebuildCatalog()
                await env.refreshCatalog()
              }
            } catch {
              statusMessage = ModelFactory.formatError(error)
            }
          }
          if !settings.apiKey.isEmpty, KeychainStore.loadAPIKey() != settings.apiKey {
            Text("Key is in memory only until you save to Keychain.")
              .font(.caption)
              .foregroundStyle(.orange)
          }
          Button("Clear key", role: .destructive) {
            do {
              try settings.clearAPIKey()
              statusMessage = "Key cleared from memory and Keychain."
              Task { await env.rebuildCatalog() }
            } catch {
              statusMessage = ModelFactory.formatError(error)
            }
          }
          Text("Dev only. Production apps must use Proxied auth so the OpenRouter key never ships in the binary. Keys are stored with WhenUnlockedThisDeviceOnly (not iCloud-synced).")
            .font(.caption)
            .foregroundStyle(.secondary)
        } else {
          TextField("Proxy base URL (https://…)", text: $settings.proxyBaseURL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .textContentType(.URL)
            .font(.body.monospaced())
            .onChange(of: settings.proxyBaseURL) { _, _ in settings.persistNonSecrets() }

          HStack {
            Group {
              if showProxyToken {
                TextField("X-App-Token (optional)", text: $settings.proxyAppToken)
                  .textInputAutocapitalization(.never)
                  .autocorrectionDisabled()
                  .textContentType(.none)
              } else {
                SecureField("X-App-Token (optional)", text: $settings.proxyAppToken)
                  .textContentType(.none)
              }
            }
            .font(.body.monospaced())
            .privacySensitive()
            Button(showProxyToken ? "Hide" : "Show") { showProxyToken.toggle() }
              .font(.caption)
          }

          Button("Save proxy settings") {
            do {
              // Validates HTTPS / loopback before persisting secrets.
              _ = try settings.baseURL()
              try settings.saveSecretsToKeychain()
              settings.persistNonSecrets()
              statusMessage = "Proxy URL saved; token stored in Keychain."
              Task {
                await env.rebuildCatalog()
                await env.refreshCatalog()
              }
            } catch {
              statusMessage = ModelFactory.formatError(error)
            }
          }
          Button("Clear proxy token", role: .destructive) {
            do {
              try settings.clearProxyToken()
              statusMessage = "Proxy token cleared."
            } catch {
              statusMessage = ModelFactory.formatError(error)
            }
          }
          Text(
            "HTTPS required (http://localhost or 127.0.0.1 only for local relays). Proxy token is Keychain-only — never UserDefaults. Catalog and chat both forward AuthMode.proxied headers."
          )
          .font(.caption)
          .foregroundStyle(.secondary)
        }
      }

      Section("Reasoning effort") {
        Picker("Effort", selection: $settings.effort) {
          ForEach(DemoSettings.EffortChoice.allCases) { choice in
            Text(choice.rawValue).tag(choice)
          }
        }
        .onChange(of: settings.effort) { _, _ in settings.persistNonSecrets() }
        Text("“Model suggested” uses catalog `suggestedReasoning`. Fixed effort wins over framework per-request hints.")
          .font(.caption)
          .foregroundStyle(.secondary)
      }

      Section("Session options") {
        Toggle("Strict capabilities", isOn: $settings.strictCapabilities)
        Toggle("Enable client tools when model supports tools", isOn: $settings.enableClientTools)
      }
      .onChange(of: settings.strictCapabilities) { _, _ in settings.persistNonSecrets() }
      .onChange(of: settings.enableClientTools) { _, _ in settings.persistNonSecrets() }

      Section("Active model") {
        if let model = settings.selectedModel {
          LabeledContent("Selected", value: model.id)
          ModelCapabilityBadges(ui: model.uiConfiguration)
        } else {
          Text("None — pick one in Catalog or resolve a hand-typed id.")
            .foregroundStyle(.secondary)
        }
        TextField("Hand-typed model id", text: $settings.handTypedModelID)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .font(.body.monospaced())
          .onChange(of: settings.handTypedModelID) { _, _ in settings.persistNonSecrets() }
      }

      if let statusMessage {
        Section {
          Text(statusMessage)
            .font(.footnote)
        }
      }

      Section {
        LabeledContent("Secrets", value: "Keychain only")
        LabeledContent("Proxy URL", value: "HTTPS (or loopback HTTP)")
        LabeledContent("AuthMode logs", value: "Redacted")
        if settings.dismissedDevKeyBanner {
          Button("Show dev-key notice again") {
            settings.resetDevKeyBanner()
            statusMessage = "Dev-key notice will show on Catalog and Chat."
          }
        }
      } header: {
        Text("Security")
      } footer: {
        Text("Never commit API keys. Production apps should use AuthMode.proxied.")
      }

      Section("About") {
        LabeledContent("App", value: "OpenRouterDemo")
        LabeledContent("Package", value: "OpenRouterForFoundationModels")
        NavigationLink {
          DocsBrowserView()
        } label: {
          Label("Open documentation", systemImage: "book")
        }
        NavigationLink {
          FrameworkTestLabView()
        } label: {
          Label("Framework tests", systemImage: "checkmark.diamond")
        }
      }
    }
    .navigationTitle("Settings")
  }
}

struct ModelCapabilityBadges: View {
  let ui: ModelUIConfiguration

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 6) {
        ForEach(chips, id: \.self) { item in
          Text(item)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.secondary.opacity(0.15), in: Capsule())
        }
      }
    }
  }

  private var chips: [String] {
    var list: [String] = []
    if ui.isFree { list.append("FREE") }
    list.append(contentsOf: ui.featureLabels)
    if ui.showReasoningControls {
      list.append("effort:\(ui.defaultEffort?.rawValue ?? "—")")
    }
    return list
  }
}
