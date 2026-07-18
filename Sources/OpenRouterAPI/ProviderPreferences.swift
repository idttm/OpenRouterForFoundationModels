import Foundation

/// OpenRouter `provider` routing object.
///
/// See: https://openrouter.ai/docs/guides/routing/provider-selection
public struct ProviderPreferences: Sendable, Hashable, Codable {
  public var order: [String]?
  public var allowFallbacks: Bool?
  public var requireParameters: Bool?
  public var dataCollection: DataCollection?
  public var zdr: Bool?
  public var only: [String]?
  public var ignore: [String]?
  public var quantizations: [String]?
  public var sort: Sort?
  public var maxPrice: MaxPrice?
  public var preferredMinThroughput: Double?
  public var preferredMaxLatency: Double?

  public init(
    order: [String]? = nil,
    allowFallbacks: Bool? = nil,
    requireParameters: Bool? = nil,
    dataCollection: DataCollection? = nil,
    zdr: Bool? = nil,
    only: [String]? = nil,
    ignore: [String]? = nil,
    quantizations: [String]? = nil,
    sort: Sort? = nil,
    maxPrice: MaxPrice? = nil,
    preferredMinThroughput: Double? = nil,
    preferredMaxLatency: Double? = nil
  ) {
    self.order = order
    self.allowFallbacks = allowFallbacks
    self.requireParameters = requireParameters
    self.dataCollection = dataCollection
    self.zdr = zdr
    self.only = only
    self.ignore = ignore
    self.quantizations = quantizations
    self.sort = sort
    self.maxPrice = maxPrice
    self.preferredMinThroughput = preferredMinThroughput
    self.preferredMaxLatency = preferredMaxLatency
  }

  public enum Sort: String, Sendable, Hashable, Codable {
    case price
    case throughput
    case latency
  }

  public enum DataCollection: String, Sendable, Hashable, Codable {
    case allow
    case deny
  }

  public struct MaxPrice: Sendable, Hashable, Codable {
    public var prompt: Double?
    public var completion: Double?

    public init(prompt: Double? = nil, completion: Double? = nil) {
      self.prompt = prompt
      self.completion = completion
    }
  }

  private enum CodingKeys: String, CodingKey {
    case order, only, ignore, quantizations, sort, zdr
    case allowFallbacks = "allow_fallbacks"
    case requireParameters = "require_parameters"
    case dataCollection = "data_collection"
    case maxPrice = "max_price"
    case preferredMinThroughput = "preferred_min_throughput"
    case preferredMaxLatency = "preferred_max_latency"
  }
}
