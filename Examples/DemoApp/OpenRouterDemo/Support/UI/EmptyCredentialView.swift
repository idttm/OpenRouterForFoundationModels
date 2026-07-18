import SwiftUI

struct EmptyCredentialView: View {
  var title: String = "Add an API key"
  var message: String = "Save an OpenRouter key in Settings (Keychain) to load models and chat."
  var actionTitle: String = "Open Settings"
  var action: () -> Void

  var body: some View {
    ContentUnavailableView {
      Label(title, systemImage: "key.fill")
    } description: {
      Text(message)
    } actions: {
      Button(actionTitle, action: action)
        .buttonStyle(.borderedProminent)
    }
  }
}

struct SectionFooterHint: View {
  let text: String
  var body: some View {
    Text(text)
      .font(.caption)
      .foregroundStyle(.secondary)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}
