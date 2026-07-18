import SwiftUI

/// Secondary demos nested under one primary tab (HIG: keep ~5 root tabs).
struct LabsView: View {
  var body: some View {
    List {
      Section {
        Text("Hands-on labs and smoke tests. Pick a model in Catalog first when a lab needs OpenRouter.")
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .listRowBackground(Color.clear)
      }

      Section("Framework") {
        NavigationLink {
          FrameworkTestLabView()
        } label: {
          Label("Run framework tests", systemImage: "checkmark.diamond")
        }
        NavigationLink {
          DocsBrowserView()
        } label: {
          Label("Documentation", systemImage: "book")
        }
      }

      Section("Session labs") {
        NavigationLink {
          ToolsLabView()
        } label: {
          Label("Client tools", systemImage: "wrench.and.screwdriver")
        }
        NavigationLink {
          GuidedView()
        } label: {
          Label("Guided generation", systemImage: "list.bullet.rectangle")
        }
        NavigationLink {
          ProfilesView()
        } label: {
          Label("Dynamic Profiles", systemImage: "person.3")
        }
      }

      Section("Routing") {
        NavigationLink {
          AdvancedView()
        } label: {
          Label("Plugins & provider", systemImage: "slider.horizontal.3")
        }
      }
    }
    .navigationTitle("Labs")
  }
}
