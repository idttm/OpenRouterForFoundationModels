import Foundation

/// Response from `GET /api/v1/models`.
package struct ModelsListResponse: Sendable, Decodable {
  package var data: [ModelDescriptor]
}

/// A single model descriptor from the OpenRouter models catalog.
package struct ModelDescriptor: Sendable, Hashable, Decodable {
  package var id: String
  package var name: String?
  package var created: Int?
  package var description: String?
  package var contextLength: Int?
  package var architecture: Architecture?
  package var pricing: Pricing?
  package var topProvider: TopProvider?
  package var supportedParameters: [String]?
  package var reasoning: ReasoningInfo?

  package init(
    id: String,
    name: String? = nil,
    created: Int? = nil,
    description: String? = nil,
    contextLength: Int? = nil,
    architecture: Architecture? = nil,
    pricing: Pricing? = nil,
    topProvider: TopProvider? = nil,
    supportedParameters: [String]? = nil,
    reasoning: ReasoningInfo? = nil
  ) {
    self.id = id
    self.name = name
    self.created = created
    self.description = description
    self.contextLength = contextLength
    self.architecture = architecture
    self.pricing = pricing
    self.topProvider = topProvider
    self.supportedParameters = supportedParameters
    self.reasoning = reasoning
  }

  private enum CodingKeys: String, CodingKey {
    case id, name, created, description, architecture, pricing, reasoning
    case contextLength = "context_length"
    case topProvider = "top_provider"
    case supportedParameters = "supported_parameters"
  }

  package struct Architecture: Sendable, Hashable, Decodable {
    package var modality: String?
    package var inputModalities: [String]?
    package var outputModalities: [String]?
    package var tokenizer: String?

    package init(
      modality: String? = nil,
      inputModalities: [String]? = nil,
      outputModalities: [String]? = nil,
      tokenizer: String? = nil
    ) {
      self.modality = modality
      self.inputModalities = inputModalities
      self.outputModalities = outputModalities
      self.tokenizer = tokenizer
    }

    private enum CodingKeys: String, CodingKey {
      case modality, tokenizer
      case inputModalities = "input_modalities"
      case outputModalities = "output_modalities"
    }
  }

  package struct Pricing: Sendable, Hashable, Decodable {
    package var prompt: String?
    package var completion: String?
    package var request: String?
    package var image: String?
    package var webSearch: String?
    package var inputCacheRead: String?
    package var inputCacheWrite: String?

    package init(
      prompt: String? = nil,
      completion: String? = nil,
      request: String? = nil,
      image: String? = nil,
      webSearch: String? = nil,
      inputCacheRead: String? = nil,
      inputCacheWrite: String? = nil
    ) {
      self.prompt = prompt
      self.completion = completion
      self.request = request
      self.image = image
      self.webSearch = webSearch
      self.inputCacheRead = inputCacheRead
      self.inputCacheWrite = inputCacheWrite
    }

    private enum CodingKeys: String, CodingKey {
      case prompt, completion, request, image
      case webSearch = "web_search"
      case inputCacheRead = "input_cache_read"
      case inputCacheWrite = "input_cache_write"
    }
  }

  package struct TopProvider: Sendable, Hashable, Decodable {
    package var contextLength: Int?
    package var maxCompletionTokens: Int?
    package var isModerated: Bool?

    package init(
      contextLength: Int? = nil,
      maxCompletionTokens: Int? = nil,
      isModerated: Bool? = nil
    ) {
      self.contextLength = contextLength
      self.maxCompletionTokens = maxCompletionTokens
      self.isModerated = isModerated
    }

    private enum CodingKeys: String, CodingKey {
      case contextLength = "context_length"
      case maxCompletionTokens = "max_completion_tokens"
      case isModerated = "is_moderated"
    }
  }

  package struct ReasoningInfo: Sendable, Hashable, Decodable {
    package var supportedEfforts: [String]?
    package var defaultEffort: String?
    package var defaultEnabled: Bool?
    package var mandatory: Bool?
    package var supportsMaxTokens: Bool?

    package init(
      supportedEfforts: [String]? = nil,
      defaultEffort: String? = nil,
      defaultEnabled: Bool? = nil,
      mandatory: Bool? = nil,
      supportsMaxTokens: Bool? = nil
    ) {
      self.supportedEfforts = supportedEfforts
      self.defaultEffort = defaultEffort
      self.defaultEnabled = defaultEnabled
      self.mandatory = mandatory
      self.supportsMaxTokens = supportsMaxTokens
    }

    private enum CodingKeys: String, CodingKey {
      case mandatory
      case supportedEfforts = "supported_efforts"
      case defaultEffort = "default_effort"
      case defaultEnabled = "default_enabled"
      case supportsMaxTokens = "supports_max_tokens"
    }
  }
}
