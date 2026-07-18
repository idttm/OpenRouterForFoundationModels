import SwiftUI

/// ChatGPT / Grok–style message composer.
///
/// - Rounded rect (not Capsule) so multi-line height is correct
/// - Leading + , trailing ↑ / stop
/// - Single local `@FocusState` only (no parent dual-binding cycles)
struct ChatComposerBar: View {
  @Binding var text: String
  var isStreaming: Bool
  var isEnabled: Bool
  /// Set to `true` to focus the field (e.g. suggestion tap). Auto-resets.
  @Binding var focusToken: Int
  var onSend: () -> Void
  var onStop: () -> Void
  var onPlus: (() -> Void)? = nil

  @FocusState private var focused: Bool

  private var canSend: Bool {
    isEnabled
      && !isStreaming
      && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private let corner: CGFloat = 22

  var body: some View {
    HStack(alignment: .center, spacing: 10) {
      Button {
        onPlus?()
      } label: {
        Image(systemName: "plus")
          .font(.system(size: 16, weight: .semibold))
          .foregroundStyle(.secondary)
          .frame(width: 32, height: 32)
          .background(Color.primary.opacity(0.06), in: Circle())
      }
      .buttonStyle(.plain)
      .disabled(!isEnabled || isStreaming)
      .accessibilityLabel("More")

      TextField("Message", text: $text, axis: .vertical)
        .font(.body)
        .textFieldStyle(.plain)
        .lineLimit(1...5)
        .focused($focused)
        .disabled(!isEnabled || isStreaming)
        .frame(minHeight: 22)
        .padding(.vertical, 6)

      Group {
        if isStreaming {
          Button(action: onStop) {
            Image(systemName: "stop.circle.fill")
              .font(.system(size: 30))
              .foregroundStyle(.primary)
          }
          .accessibilityLabel("Stop")
        } else {
          Button(action: {
            focused = false
            onSend()
          }) {
            Image(systemName: "arrow.up.circle.fill")
              .font(.system(size: 30))
              .symbolRenderingMode(.hierarchical)
              .foregroundStyle(canSend ? Color.accentColor : Color.secondary.opacity(0.3))
          }
          .disabled(!canSend)
          .accessibilityLabel("Send")
        }
      }
      .buttonStyle(.plain)
    }
    .padding(.leading, 8)
    .padding(.trailing, 6)
    .padding(.vertical, 6)
    .background(
      RoundedRectangle(cornerRadius: corner, style: .continuous)
        .fill(Color(.secondarySystemBackground))
    )
    .overlay(
      RoundedRectangle(cornerRadius: corner, style: .continuous)
        .strokeBorder(
          focused ? Color.accentColor.opacity(0.4) : Color.primary.opacity(0.08),
          lineWidth: focused ? 1.5 : 1
        )
    )
    .padding(.horizontal, 12)
    .padding(.top, 8)
    .padding(.bottom, 8)
    .background(Color(.systemBackground))
    .onChange(of: focusToken) { _, _ in
      focused = true
    }
  }

  func resignKeyboard() {
    focused = false
  }
}
