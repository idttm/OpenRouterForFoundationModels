import SwiftUI

struct FeatureMatrixView: View {
  private var grouped: [(String, [FeatureMatrix.Row])] {
    Dictionary(grouping: FeatureMatrix.rows) { row in
      if row.id.hasPrefix("auth") { return "Auth" }
      if row.id.hasPrefix("catalog") || row.id == "ui-config" { return "Catalog" }
      if row.id.hasPrefix("chat") || row.id == "reasoning" || row.id == "client-tools"
        || row.id == "guided" || row.id == "profiles"
      {
        return "Session"
      }
      if row.id == "plugins" || row.id == "provider" || row.id == "fallbacks" {
        return "Routing"
      }
      return "Other"
    }
    .map { ($0.key, $0.value) }
    .sorted { lhs, rhs in
      let order = ["Auth", "Catalog", "Session", "Routing", "Other"]
      return (order.firstIndex(of: lhs.0) ?? 99) < (order.firstIndex(of: rhs.0) ?? 99)
    }
  }

  var body: some View {
    List {
      Section {
        Text("Living checklist: package capability → demo surface → docs. Keep in sync with Docs/FeatureMatrix.md.")
          .font(.footnote)
          .foregroundStyle(.secondary)
      }

      Section("Open docs") {
        NavigationLink {
          DocsBrowserView()
        } label: {
          Label("Browse all documentation", systemImage: "book")
        }
        NavigationLink {
          FrameworkTestLabView()
        } label: {
          Label("Run framework tests", systemImage: "checkmark.diamond")
        }
      }

      Section {
        LabeledContent("Demo", value: "iOS 27.0+")
        LabeledContent("Package", value: "OS 27 platforms")
        LabeledContent("Xcode", value: "27+")
      } header: {
        Text("Requirements")
      } footer: {
        Text("Server-side LanguageModel providers require OS 27.")
      }

      ForEach(grouped, id: \.0) { group, rows in
        Section(group) {
          ForEach(rows) { row in
            VStack(alignment: .leading, spacing: 6) {
              HStack {
                Image(systemName: row.verified ? "checkmark.seal.fill" : "questionmark.circle")
                  .foregroundStyle(row.verified ? .green : .orange)
                  .accessibilityLabel(row.verified ? "Verified" : "Unverified")
                Text(row.capability)
                  .font(.subheadline.weight(.semibold))
              }
              labeled("API", row.packageAPI)
              labeled("Demo", row.demoSurface)
              labeled("Doc", row.doc)
            }
            .padding(.vertical, 2)
          }
        }
      }
    }
    .navigationTitle("Matrix")
  }

  private func labeled(_ title: String, _ value: String) -> some View {
    HStack(alignment: .top) {
      Text(title)
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
        .frame(width: 40, alignment: .leading)
      Text(value)
        .font(.caption)
        .textSelection(.enabled)
    }
  }
}
