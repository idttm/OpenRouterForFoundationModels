import Foundation
import Testing

@testable import OpenRouterAPI
@testable import OpenRouterForFoundationModels

@Suite struct CatalogTests {
  @Test func derivesCapabilitiesFromDescriptor() {
    let descriptor = ModelDescriptor(
      id: "openai/gpt-test",
      name: "Test",
      contextLength: 128_000,
      architecture: .init(
        modality: "text+image->text",
        inputModalities: ["image", "text"],
        outputModalities: ["text"]
      ),
      pricing: .init(prompt: "0.001", completion: "0.002"),
      supportedParameters: ["tools", "structured_outputs", "temperature", "reasoning"],
      reasoning: .init(
        supportedEfforts: ["high", "medium", "low"],
        defaultEffort: "medium",
        defaultEnabled: true,
        mandatory: false,
        supportsMaxTokens: false
      )
    )
    let model = OpenRouterModel(descriptor: descriptor)
    #expect(model.capabilities.toolCalling)
    #expect(model.capabilities.guidedGeneration)
    #expect(model.capabilities.vision)
    #expect(model.capabilities.samplingParams)
    #expect(model.capabilities.reasoning)
    #expect(model.reasoning?.supportedEfforts.contains(.high) == true)
    #expect(model.pricing?.prompt == Decimal(string: "0.001"))
    #expect(!model.isFree)
    #expect(model.isCatalogBacked)
  }

  @Test func filterMatchesQueryAndFlags() {
    let models = [
      OpenRouterModel(
        id: "a/vision",
        name: "Vision",
        capabilities: .init(toolCalling: true, guidedGeneration: false, vision: true)
      ),
      OpenRouterModel(
        id: "b/tools",
        name: "Tools Only",
        capabilities: .init(
          toolCalling: true, guidedGeneration: true, vision: false, reasoning: true
        )
      ),
    ]
    let filter = ModelFilter(query: "tools", requiresReasoning: true)
    let hit = models.filter { filter.matches($0) }
    #expect(hit.map(\.id) == ["b/tools"])
  }

  @Test func refreshForwardsProxiedHeaders() async throws {
    let body = Data(#"{"data":[]}"#.utf8)
    let transport = CatalogHeaderTransport(status: 200, body: body)
    let client = OpenRouterClient(
      configuration: .init(auth: .proxied(headers: [:]), baseURL: URL(string: "https://proxy.example/v1")!),
      transport: transport
    )
    let catalog = OpenRouterModelCatalog(
      client: client,
      requestHeaders: ["X-App-Token": "relay-secret"]
    )
    _ = try await catalog.refresh(force: true)
    #expect(transport.requests.count == 1)
    #expect(transport.requests.first?.value(forHTTPHeaderField: "X-App-Token") == "relay-secret")
  }
}

// MARK: - Test transport (package-visible HTTPTransport)

final class CatalogHeaderTransport: HTTPTransport, @unchecked Sendable {
  private let status: Int
  private let body: Data
  private(set) var requests: [URLRequest] = []

  init(status: Int, body: Data) {
    self.status = status
    self.body = body
  }

  func data(for request: URLRequest) async throws -> (Data, URLResponse) {
    requests.append(request)
    let response = HTTPURLResponse(
      url: request.url!,
      statusCode: status,
      httpVersion: nil,
      headerFields: nil
    )!
    return (body, response)
  }

  func bytes(
    for request: URLRequest
  ) async throws -> (AsyncThrowingStream<UInt8, Error>, URLResponse) {
    requests.append(request)
    let response = HTTPURLResponse(
      url: request.url!,
      statusCode: status,
      httpVersion: nil,
      headerFields: nil
    )!
    let stream = AsyncThrowingStream<UInt8, Error> { cont in
      for b in body { cont.yield(b) }
      cont.finish()
    }
    return (stream, response)
  }
}

