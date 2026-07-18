import Foundation

/// OpenRouter server-side plugins (`web`, `file-parser`, …).
public struct OpenRouterPlugin: Sendable, Hashable, Codable {
  public var id: String
  public var enabled: Bool?
  /// Extra plugin-specific keys encoded flat beside `id`/`enabled`.
  public var options: [String: JSONValue]

  public init(id: String, enabled: Bool? = nil, options: [String: JSONValue] = [:]) {
    self.id = id
    self.enabled = enabled
    self.options = options
  }

  public static let web = OpenRouterPlugin(id: "web")
  public static let fileParser = OpenRouterPlugin(id: "file-parser")
  public static let responseHealing = OpenRouterPlugin(id: "response-healing")
  public static let contextCompression = OpenRouterPlugin(id: "context-compression")

  public static func web(maxResults: Int) -> OpenRouterPlugin {
    OpenRouterPlugin(id: "web", options: ["max_results": .number(Double(maxResults))])
  }

  private enum CodingKeys: String, CodingKey {
    case id, enabled
  }
  private struct DynamicKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled)
    options = [:]
    let fixed = Set(["id", "enabled"])
    let dynamic = try decoder.container(keyedBy: DynamicKey.self)
    for key in dynamic.allKeys where !fixed.contains(key.stringValue) {
      options[key.stringValue] = try dynamic.decode(JSONValue.self, forKey: key)
    }
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(id, forKey: .id)
    try c.encodeIfPresent(enabled, forKey: .enabled)
    if !options.isEmpty {
      var dynamic = encoder.container(keyedBy: DynamicKey.self)
      for (key, value) in options {
        try dynamic.encode(value, forKey: DynamicKey(stringValue: key))
      }
    }
  }
}

// JSONValue is package-level; re-export usage for plugins via public bridge
// by making options use Codable-friendly types in the public API of the bridge.
// Keep options as package-visible for OpenRouterAPI consumers in the same package.
extension OpenRouterPlugin {
  /// Package helper so the bridge can construct plugins without leaking JSONValue publicly.
  package static func make(id: String, enabled: Bool? = nil, options: [String: JSONValue] = [:])
    -> OpenRouterPlugin
  {
    OpenRouterPlugin(id: id, enabled: enabled, options: options)
  }
}
