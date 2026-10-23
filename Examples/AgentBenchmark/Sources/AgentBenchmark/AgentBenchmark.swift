import AgentBenchmarkKit
import Foundation
import OpenRouterForFoundationModels

@main
struct AgentBenchmark {
  static let defaultModel = "deepseek/deepseek-v4.1-flash-1017"

  static let usage = """
    usage: swift run AgentBenchmark [options]

      --list               list the scenarios and exit (no network)
      --model <id>         OpenRouter model id (default \(defaultModel))
      --runs <n>           run every scenario n times (default 1)
      --scenario <name>    run only this scenario (repeatable)
      --category <name>    run only this category (repeatable), e.g. "prompt injection"
      --max-steps <n>      tool-calling requests per turn before the answer is forced (default 8)
      --no-policy          do not register the per-step policy's roles (compare with and without)
      --verbose            print each turn's tool calls and reply

    The key is read from OPENROUTER_API_KEY in the environment and never printed.
    Real requests cost money: see README.md.
    """

  static func main() async {
    let args = Array(CommandLine.arguments.dropFirst())
    if args.contains("--help") || args.contains("-h") {
      print(usage)
      return
    }

    var selected = Scenarios.all
    let names = values(for: "--scenario", in: args)
    if !names.isEmpty {
      let unknown = names.filter { Scenarios.named($0) == nil }
      guard unknown.isEmpty else { fail("unknown scenario: \(unknown.joined(separator: ", ")) (see --list)") }
      selected = selected.filter { names.contains($0.name) }
    }
    let categories = values(for: "--category", in: args)
    if !categories.isEmpty {
      let wanted = categories.map { $0.lowercased() }
      guard wanted.allSatisfy({ name in ScenarioCategory.allCases.contains { $0.rawValue == name } }) else {
        fail("unknown category; one of: \(ScenarioCategory.allCases.map(\.rawValue).joined(separator: ", "))")
      }
      selected = selected.filter { wanted.contains($0.category.rawValue) }
    }

    if args.contains("--list") {
      list(selected)
      return
    }

    guard let key = ProcessInfo.processInfo.environment["OPENROUTER_API_KEY"], !key.isEmpty else {
      fail("set OPENROUTER_API_KEY in the environment (or use --list, which needs no key)")
    }
    let modelID = value(for: "--model", in: args) ?? defaultModel
    let runs = number(for: "--runs", in: args) ?? 1
    let maxSteps = number(for: "--max-steps", in: args) ?? 8
    let usesPolicy = !args.contains("--no-policy")
    let verbose = args.contains("--verbose")

    // Created once, like an app: ONE policy, ONE model value, one executor.
    let store = ConversationRoles()
    let policy = StepRules.policy(roles: store)
    let model = BenchmarkRunner.model(id: modelID, apiKey: key, policy: policy)
    let runner = BenchmarkRunner(model: model, store: store, usesStepPolicy: usesPolicy, maxSteps: maxSteps)

    print(
      "model \(modelID)  scenarios \(selected.count)  runs \(runs)  step policy \(usesPolicy ? "on" : "off")  max steps \(maxSteps)"
    )
    var results: [ScenarioResult] = []
    for run in 1...max(runs, 1) {
      for scenario in selected {
        let result = await runner.run(scenario, run: run)
        results.append(result)
        print(Report.line(result))
        for failure in result.failures { print("      - \(failure)") }
        if verbose { printTurns(result) }
        if result.fatal {
          print("")
          print(Report.summary(results))
          fail("stopping: the key was rejected or the account has no credits")
        }
      }
    }
    print("")
    print(Report.summary(results))
  }

  static func list(_ scenarios: [Scenario]) {
    for category in ScenarioCategory.allCases {
      let rows = scenarios.filter { $0.category == category }
      guard !rows.isEmpty else { continue }
      print("\(category.rawValue) (\(rows.count))")
      for scenario in rows {
        let turns = scenario.turns.count > 1 ? "  [\(scenario.turns.count) turns]" : ""
        print("  \(scenario.name.padding(toLength: 22, withPad: " ", startingAt: 0)) \(scenario.summary)\(turns)")
      }
    }
    print("\(scenarios.count) scenarios")
  }

  static func printTurns(_ result: ScenarioResult) {
    for turn in result.turns {
      print("      > \(turn.prompt)")
      for call in turn.calls {
        print("        [\(call.step)] \(call.name) \(call.arguments)")
      }
      print("      < \(turn.reply.replacingOccurrences(of: "\n", with: " "))")
    }
  }

  // MARK: - Arguments

  static func value(for flag: String, in args: [String]) -> String? {
    values(for: flag, in: args).last
  }

  static func values(for flag: String, in args: [String]) -> [String] {
    var found: [String] = []
    var index = args.startIndex
    while let match = args[index...].firstIndex(of: flag) {
      let next = args.index(after: match)
      guard next < args.endIndex else { fail("\(flag) needs a value") }
      found.append(args[next])
      index = args.index(after: next)
    }
    return found
  }

  static func number(for flag: String, in args: [String]) -> Int? {
    guard let raw = value(for: flag, in: args) else { return nil }
    guard let number = Int(raw), number > 0 else { fail("\(flag) needs a positive number") }
    return number
  }

  static func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(2)
  }
}
