import Foundation
import FoundationModels
import OpenRouterForFoundationModels

@main
struct OpenRouterExample {
  static func main() async {
    let args = Array(CommandLine.arguments.dropFirst())
    let key = ProcessInfo.processInfo.environment["OPENROUTER_API_KEY"] ?? ""

    if args.contains("--list") {
      let freeOnly = args.contains("--free")
      let useCase = parseUseCase(args)
      await listModels(key: key, freeOnly: freeOnly, useCase: useCase)
      return
    }

    if args.contains("--inspect") {
      let id = value(for: "--model", in: args) ?? args.last(where: { !$0.hasPrefix("--") })
      guard let id else {
        fputs("usage: --inspect --model <id>\n", stderr)
        exit(2)
      }
      await inspect(id: id, key: key)
      return
    }

    let modelID = value(for: "--model", in: args) ?? "openrouter/auto"
    let effortRaw = value(for: "--effort", in: args)
    let prompt = args.last(where: { !$0.hasPrefix("--") && $0 != modelID && $0 != effortRaw })
      ?? "Say hello in one short sentence."

    // Resolve hand-typed ids against the catalog so free models get real tools/reasoning.
    let catalog = try? OpenRouterModelCatalog(auth: .apiKey(key))
    let resolved: OpenRouterModel
    if let catalog {
      do {
        resolved = try await catalog.resolveIfPresent(id: modelID)
      } catch {
        fputs("catalog error: \(error)\n", stderr)
        resolved = OpenRouterModel(id: modelID)
      }
    } else {
      resolved = OpenRouterModel(id: modelID)
    }

    var reasoning: OpenRouterReasoning? = nil
    if let effortRaw, let effort = OpenRouterReasoning.Effort(rawValue: effortRaw) {
      reasoning = .effort(effort)
    }

    let model = OpenRouterLanguageModel(
      catalogModel: resolved,
      auth: .apiKey(key),
      reasoning: reasoning,
      applySuggestedReasoning: reasoning == nil,
      appAttribution: .init(
        referer: "https://github.com/idttm/OpenRouterForFoundationModels",
        title: "OpenRouterExample"
      )
    )

    let ui = model.uiConfiguration
    print(
      "model=\(resolved.id) free=\(ui.isFree) catalog=\(resolved.isCatalogBacked) tools=\(ui.supportsTools) reasoning=\(ui.showReasoningControls) effort=\(effortRaw ?? String(describing: model.fixedReasoning))"
    )
    print("---")

    let session = LanguageModelSession(model: model)

    do {
      for try await partial in session.streamResponse(to: prompt) {
        print("\u{001B}[2K\r\(partial.content)", terminator: "")
        fflush(stdout)
      }
      print("\n---")
      print("done.")
    } catch {
      fputs("error: \(error)\n", stderr)
      exit(1)
    }
  }

  static func listModels(key: String, freeOnly: Bool, useCase: ModelUseCase?) async {
    guard let catalog = try? OpenRouterModelCatalog(auth: .apiKey(key)) else {
      fputs("invalid catalog config\n", stderr)
      return
    }
    do {
      let all = try await catalog.refresh()
      let models: [OpenRouterModel]
      if let useCase {
        models = await catalog.models(for: useCase)
      } else if freeOnly {
        models = await catalog.freeModels()
      } else {
        models = all
      }

      print(
        "shown=\(models.count)/\(all.count) free_total=\(all.filter(\.isFree).count) filter=\(useCase.map { String(describing: $0) } ?? (freeOnly ? "free" : "all"))"
      )
      for m in models.prefix(40) {
        let ui = m.uiConfiguration
        let chips = ui.featureLabels.joined(separator: ",")
        let efforts = ui.effortOptions.map(\.rawValue).joined(separator: ",")
        print(
          "\(m.isFree ? "FREE" : "paid")\t\(m.id)\tctx=\(m.contextLength.map(String.init) ?? "-")\t[\(chips)]\tefforts=\(efforts.isEmpty ? "-" : efforts)"
        )
      }
      if models.count > 40 {
        print("… \(models.count - 40) more")
      }
    } catch {
      fputs("error: \(error)\n", stderr)
      exit(1)
    }
  }

  /// Print dynamic config for one model (what the in-app settings sheet would show).
  static func inspect(id: String, key: String) async {
    do {
      let catalog = try OpenRouterModelCatalog(auth: .apiKey(key))
      let model = try await catalog.resolve(id: id)
      let ui = model.uiConfiguration
      print("id:          \(ui.modelID)")
      print("name:        \(ui.displayName)")
      print("free:        \(ui.isFree)")
      print("catalog:     \(model.isCatalogBacked)")
      print("context:     \(ui.contextLength.map(String.init) ?? "-")")
      print("features:    \(ui.featureLabels.joined(separator: ", "))")
      print("missing:     \(ui.unavailable.map(\.shortLabel).sorted().joined(separator: ", "))")
      print("tools:       \(ui.supportsTools)")
      print("vision:      \(ui.supportsVision)")
      print("files:       \(ui.supportsFileInput)")
      print("structured:  \(ui.supportsGuidedGeneration)")
      print("reasoning:   \(ui.showReasoningControls) mandatory=\(ui.reasoningMandatory)")
      print("efforts:     \(ui.effortOptions.map(\.rawValue).joined(separator: ", "))")
      print("default:     \(ui.defaultEffort?.rawValue ?? "-")")
      print("max_tokens:  \(ui.supportsReasoningTokenBudget)")
      print("suggested:   \(String(describing: ui.suggestedReasoning))")
    } catch {
      fputs("error: \(error)\n", stderr)
      exit(1)
    }
  }

  static func parseUseCase(_ args: [String]) -> ModelUseCase? {
    guard let raw = value(for: "--use-case", in: args) else { return nil }
    switch raw {
    case "free", "freeChat": return .freeChat
    case "agent", "freeAgent": return .freeAgent
    case "reasoning", "freeReasoning": return .freeReasoning
    case "multimodal", "freeMultimodal": return .freeMultimodal
    case "structured", "freeStructured": return .freeStructured
    case "files", "freeFiles": return .freeFiles
    default: return nil
    }
  }

  static func value(for flag: String, in args: [String]) -> String? {
    guard let idx = args.firstIndex(of: flag), args.index(after: idx) < args.endIndex else {
      return nil
    }
    return args[args.index(after: idx)]
  }
}
