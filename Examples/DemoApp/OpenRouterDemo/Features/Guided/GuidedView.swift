import FoundationModels
import SwiftUI
import OpenRouterForFoundationModels

/// `@Generable` structured output demo.
struct GuidedView: View {
  @Environment(DemoEnvironment.self) private var env
  @State private var prompt = "Plan a 3-day trip to Lisbon under $120/day."
  @State private var plan: TripPlan?
  @State private var raw = ""
  @State private var isRunning = false
  @State private var errorText: String?

  var body: some View {
    Form {
      Section("Model") {
        Text(env.settings.activeModel.id)
          .font(.caption.monospaced())
        let ui = env.settings.activeModel.uiConfiguration
        ModelCapabilityBadges(ui: ui)
        if !ui.supportsGuidedGeneration {
          Text("Model may not advertise guided generation — strict mode can throw.")
            .font(.caption)
            .foregroundStyle(.orange)
        }
      }

      Section("Prompt") {
        TextField("Prompt", text: $prompt, axis: .vertical)
          .lineLimit(2...6)
        Button(isRunning ? "Generating…" : "Generate TripPlan") {
          Task { await run() }
        }
        .disabled(isRunning || !env.settings.hasCredential)
      }

      if let errorText {
        Section("Error") {
          Text(errorText).foregroundStyle(.red).font(.caption)
        }
      }

      if let plan {
        Section("Structured TripPlan") {
          LabeledContent("Destination", value: plan.destination)
          LabeledContent("Days", value: "\(plan.days)")
          LabeledContent("Daily budget", value: "$\(plan.dailyBudgetUSD)")
          ForEach(Array(plan.highlights.enumerated()), id: \.offset) { _, item in
            Text("• \(item)")
          }
        }
      }

      Section("Raw text fallback") {
        Text(raw.isEmpty ? "—" : raw)
          .font(.caption)
          .textSelection(.enabled)
      }
    }
    .navigationTitle("Guided")
  }

  private func run() async {
    isRunning = true
    errorText = nil
    plan = nil
    raw = ""
    defer { isRunning = false }
    do {
      let session = try ModelFactory.makeSession(
        settings: env.settings,
        tools: [],
        instructions: "Return only the structured trip plan fields requested."
      )
      let response = try await session.respond(to: prompt, generating: TripPlan.self)
      plan = response.content
      raw = """
        destination=\(response.content.destination)
        days=\(response.content.days)
        budget=\(response.content.dailyBudgetUSD)
        highlights=\(response.content.highlights.joined(separator: "; "))
        """
    } catch {
      errorText = ModelFactory.formatError(error)
    }
  }
}
