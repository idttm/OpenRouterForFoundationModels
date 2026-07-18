import SwiftUI

/// Dismissible inline notice — sits **inside** content, never over the nav bar.
struct StatusBanner: View {
  enum Kind {
    case warning
    case info

    var tint: Color {
      switch self {
      case .warning: .orange
      case .info: .accentColor
      }
    }

    var icon: String {
      switch self {
      case .warning: "exclamationmark.shield.fill"
      case .info: "info.circle.fill"
      }
    }
  }

  let kind: Kind
  let title: String
  var message: String? = nil
  var dismissTitle: String = "Dismiss"
  var onDismiss: (() -> Void)? = nil

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: kind.icon)
        .font(.body.weight(.semibold))
        .foregroundStyle(kind.tint)
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 4) {
        Text(title)
          .font(.subheadline.weight(.semibold))
          .fixedSize(horizontal: false, vertical: true)
        if let message {
          Text(message)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      if let onDismiss {
        Button(dismissTitle, action: onDismiss)
          .font(.subheadline.weight(.semibold))
          .buttonStyle(.borderless)
          .accessibilityLabel(dismissTitle)
      }
    }
    .padding(12)
    .background(kind.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .strokeBorder(kind.tint.opacity(0.25), lineWidth: 1)
    )
    .accessibilityElement(children: .combine)
  }
}
