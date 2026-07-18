import SwiftUI

struct RootTabView: View {
  @Environment(DemoEnvironment.self) private var env

  var body: some View {
    @Bindable var env = env
    TabView(selection: $env.selectedTab) {
      Tab("Catalog", systemImage: "square.grid.2x2", value: DemoEnvironment.AppTab.catalog) {
        NavigationStack { CatalogView() }
      }
      Tab("Chat", systemImage: "bubble.left.and.bubble.right", value: .chat) {
        NavigationStack { ChatView() }
      }
      Tab("Labs", systemImage: "flask", value: .labs) {
        NavigationStack { LabsView() }
      }
      Tab("Matrix", systemImage: "checklist", value: .matrix) {
        NavigationStack { FeatureMatrixView() }
      }
      Tab("Settings", systemImage: "gearshape", value: .settings) {
        NavigationStack { SettingsView() }
      }
    }
  }
}
