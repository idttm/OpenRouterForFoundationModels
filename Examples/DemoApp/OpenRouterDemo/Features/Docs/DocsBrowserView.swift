import SwiftUI

/// In-app documentation browser (bundled Markdown from package Docs/).
struct DocsBrowserView: View {
  private let docs = DemoDoc.all

  var body: some View {
    List {
      Section {
        Text("Package docs bundled with the demo. Update files under Docs/ and rebuild to refresh.")
          .font(.footnote)
          .foregroundStyle(.secondary)
      }

      Section("Guides") {
        ForEach(docs) { doc in
          NavigationLink(value: doc) {
            VStack(alignment: .leading, spacing: 4) {
              Text(doc.title)
                .font(.body.weight(.semibold))
              Text(doc.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
          }
        }
      }

      Section("On GitHub") {
        if let url = URL(string: "https://github.com/idttm/OpenRouterForFoundationModels") {
          Link(destination: url) {
            Label("Repository", systemImage: "safari")
          }
        }
      }
    }
    .navigationTitle("Docs")
    .navigationDestination(for: DemoDoc.self) { doc in
      DocDetailView(doc: doc)
    }
  }
}

struct DocDetailView: View {
  let doc: DemoDoc

  var body: some View {
    ScrollView {
      Text(doc.attributedBody)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .textSelection(.enabled)
    }
    .background(Color(.systemBackground))
    .navigationTitle(doc.title)
    .navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: - Catalog

struct DemoDoc: Identifiable, Hashable {
  let id: String
  let title: String
  let fileName: String
  let summary: String

  var attributedBody: AttributedString {
    let markdown = Self.loadMarkdown(named: fileName) ?? "# Missing\n\nCould not load \(fileName)."
    do {
      return try AttributedString(
        markdown: markdown,
        options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
      )
    } catch {
      return AttributedString(markdown)
    }
  }

  static let all: [DemoDoc] = [
    DemoDoc(
      id: "demo",
      title: "Demo app",
      fileName: "DemoApp.md",
      summary: "Tabs, security UX, how to run OpenRouterDemo"
    ),
    DemoDoc(
      id: "architecture",
      title: "Architecture",
      fileName: "Architecture.md",
      summary: "Modules, request path, auth, executor cache"
    ),
    DemoDoc(
      id: "catalog",
      title: "Catalog & free models",
      fileName: "CatalogAndFreeModels.md",
      summary: "Filters, resolve, UI configuration"
    ),
    DemoDoc(
      id: "profiles",
      title: "Dynamic Profiles",
      fileName: "DynamicProfiles.md",
      summary: "Apple Profiles + OpenRouter models"
    ),
    DemoDoc(
      id: "matrix",
      title: "Feature matrix",
      fileName: "FeatureMatrix.md",
      summary: "Capability checklist package ↔ demo ↔ docs"
    ),
    DemoDoc(
      id: "testing",
      title: "Testing",
      fileName: "Testing.md",
      summary: "Unit tests and OS requirements"
    ),
    DemoDoc(
      id: "maintenance",
      title: "Maintenance",
      fileName: "MAINTENANCE.md",
      summary: "Keep package, demo, and docs in sync"
    ),
  ]

  private static func loadMarkdown(named fileName: String) -> String? {
    let base = (fileName as NSString).deletingPathExtension
    let ext = (fileName as NSString).pathExtension
    // Bundled under Docs/ via XcodeGen resources
    if let url = Bundle.main.url(forResource: base, withExtension: ext, subdirectory: "Docs")
      ?? Bundle.main.url(forResource: base, withExtension: ext)
    {
      return try? String(contentsOf: url, encoding: .utf8)
    }
    return nil
  }
}
