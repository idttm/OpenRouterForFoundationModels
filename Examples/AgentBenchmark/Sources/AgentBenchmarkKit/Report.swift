import Foundation

/// Text tables over scenario results.
public enum Report {
  /// One line for a finished scenario run.
  public static func line(_ result: ScenarioResult) -> String {
    let steps = result.turns.map(\.steps).reduce(0, +)
    let seconds = result.turns.map { Self.seconds($0.latency) }.reduce(0, +)
    let mark = result.passed ? "pass" : "FAIL"
    return "\(mark)  \(pad(result.scenario.name, 22)) run \(result.run)  \(steps) steps  "
      + "\(group(result.tokens.input + result.tokens.output)) tok  \(money(result.cost))  "
      + String(format: "%.1f s", seconds)
  }

  /// A table per category (tokens and cost averaged per scenario run;
  /// latency over turns), a total, and the pass rate and cost of each run.
  public static func summary(_ results: [ScenarioResult]) -> String {
    var lines: [String] = []
    let header = [
      pad("category", 20), pad("runs", 5), pad("passed", 7), pad("rate", 6), pad("tok/scenario", 12),
      pad("cached", 7), pad("cost/scenario", 13), pad("median", 8), "p90",
    ].joined(separator: " ")
    lines.append(header)
    lines.append(String(repeating: "-", count: header.count))
    for category in ScenarioCategory.allCases {
      let rows = results.filter { $0.scenario.category == category }
      guard !rows.isEmpty else { continue }
      lines.append(row(category.rawValue, rows))
    }
    lines.append(String(repeating: "-", count: header.count))
    lines.append(row("all", results))

    let runs = Set(results.map(\.run)).sorted()
    if !results.isEmpty {
      lines.append("")
      for run in runs {
        let rows = results.filter { $0.run == run }
        let passed = rows.filter(\.passed).count
        let costs = rows.compactMap(\.cost)
        let cost = costs.isEmpty ? "cost not reported" : "cost " + money(costs.reduce(0, +))
        lines.append(
          "run \(run): \(passed)/\(rows.count) passed (\(String(format: "%.3f", rate(passed, rows.count)))), \(cost)")
      }
    }
    return lines.joined(separator: "\n")
  }

  static func row(_ title: String, _ rows: [ScenarioResult]) -> String {
    let passed = rows.filter(\.passed).count
    let tokens = rows.map(\.tokens).reduce(TokenCount(), +)
    let perScenario = rows.isEmpty ? 0 : (tokens.input + tokens.output) / rows.count
    let cached = tokens.input == 0 ? "-" : String(format: "%.0f%%", 100 * Double(tokens.cachedInput) / Double(tokens.input))
    let costs = rows.compactMap(\.cost)
    let cost = costs.isEmpty ? nil : costs.reduce(0, +) / Double(costs.count)
    let latencies = rows.flatMap(\.turns).filter { $0.error == nil }.map { seconds($0.latency) }
    return [
      pad(title, 20), pad("\(rows.count)", 5), pad("\(passed)/\(rows.count)", 7),
      pad(String(format: "%.2f", rate(passed, rows.count)), 6), pad(group(perScenario), 12), pad(cached, 7),
      pad(money(cost), 13), pad(duration(percentile(latencies, 0.5)), 8), duration(percentile(latencies, 0.9)),
    ].joined(separator: " ")
  }

  // MARK: - Numbers

  /// Nearest-rank percentile; `nil` for no values.
  static func percentile(_ values: [Double], _ fraction: Double) -> Double? {
    guard !values.isEmpty else { return nil }
    let sorted = values.sorted()
    let rank = Int((fraction * Double(sorted.count)).rounded(.up))
    return sorted[min(max(rank, 1), sorted.count) - 1]
  }

  static func seconds(_ duration: Duration) -> Double {
    let parts = duration.components
    return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
  }

  static func rate(_ passed: Int, _ total: Int) -> Double {
    total == 0 ? 0 : Double(passed) / Double(total)
  }

  static func money(_ value: Double?) -> String {
    guard let value else { return "-" }
    return String(format: "$%.4f", value)
  }

  static func duration(_ value: Double?) -> String {
    guard let value else { return "-" }
    return String(format: "%.1f s", value)
  }

  static func group(_ value: Int) -> String {
    let digits = String(value)
    var out = ""
    for (index, character) in digits.enumerated() {
      if index > 0, (digits.count - index) % 3 == 0 { out.append(",") }
      out.append(character)
    }
    return out
  }

  static func pad(_ text: String, _ width: Int) -> String {
    text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
  }
}
