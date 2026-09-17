import SwiftUI
import UIKit

@MainActor
enum KeyboardDismiss {
  /// Force-resign first responder (works when SwiftUI FocusState is flaky with multiline fields).
  static func resign() {
    UIApplication.shared.sendAction(
      #selector(UIResponder.resignFirstResponder),
      to: nil,
      from: nil,
      for: nil
    )
  }
}

extension View {
  /// Tap empty space to dismiss keyboard (messaging-app pattern).
  @MainActor
  func dismissKeyboardOnTap() -> some View {
    simultaneousGesture(
      TapGesture().onEnded { _ in
        KeyboardDismiss.resign()
      }
    )
  }
}
