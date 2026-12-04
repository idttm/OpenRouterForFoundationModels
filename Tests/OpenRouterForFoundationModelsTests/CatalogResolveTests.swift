import Foundation
import Testing

@testable import OpenRouterAPI
@testable import OpenRouterForFoundationModels

@Suite struct CatalogResolveTests {
  @Test func resolveHitsCacheWithoutRefresh() async throws {
    let model = OpenRouterModel(
      id: "cached/m",
      capabilities: .init(toolCalling: true),
      isCatalogBacked: true
    )
    let catalog = OpenRouterModelCatalog(
      client: OpenRouterClient(configuration: .init(auth: .proxied(headers: [:])))
    )
    await catalog.seed([model])
    let hit = try await catalog.resolve(id: "cached/m", refreshIfNeeded: false)
    #expect(hit.capabilities.toolCalling)
  }

  @Test func resolveUnknownThrowsWhenCacheNonEmpty() async throws {
    let catalog = OpenRouterModelCatalog(
      client: OpenRouterClient(configuration: .init(auth: .proxied(headers: [:])))
    )
    await catalog.seed([OpenRouterModel(id: "only/one", isCatalogBacked: true)])
    do {
      _ = try await catalog.resolve(id: "missing/id", refreshIfNeeded: false)
      Issue.record("expected unknownModel")
    } catch ModelCatalogError.unknownModel(let id) {
      #expect(id == "missing/id")
    }
  }

  @Test func resolveEmptyCacheThrowsCatalogEmpty() async throws {
    let catalog = OpenRouterModelCatalog(
      client: OpenRouterClient(configuration: .init(auth: .proxied(headers: [:])))
    )
    do {
      _ = try await catalog.resolve(id: "x", refreshIfNeeded: false)
      Issue.record("expected catalogEmpty")
    } catch ModelCatalogError.catalogEmpty {
      // ok
    }
  }

  @Test func resolveIfPresentSoftOnlyForUnknownId() async throws {
    let catalog = OpenRouterModelCatalog(
      client: OpenRouterClient(configuration: .init(auth: .proxied(headers: [:])))
    )
    await catalog.seed([OpenRouterModel(id: "known", isCatalogBacked: true)])
    let soft = try await catalog.resolveIfPresent(id: "unknown:free", refreshIfNeeded: false)
    #expect(!soft.isCatalogBacked)
    #expect(soft.isFree)

    let hard = try await catalog.resolveIfPresent(id: "known", refreshIfNeeded: false)
    #expect(hard.isCatalogBacked)
  }

  @Test func resolveIfPresentRethrowsTransportErrors() async throws {
    final class FailTransport: HTTPTransport, @unchecked Sendable {
      func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        throw URLError(.notConnectedToInternet)
      }
      func bytes(for request: URLRequest) async throws -> (AsyncThrowingStream<UInt8, Error>, URLResponse) {
        throw URLError(.notConnectedToInternet)
      }
    }
    let client = OpenRouterClient(
      configuration: .init(auth: .apiKey("k"), baseURL: URL(string: "https://openrouter.ai/api/v1")!),
      transport: FailTransport()
    )
    let catalog = OpenRouterModelCatalog(client: client)
    do {
      _ = try await catalog.resolveIfPresent(id: "any/id", refreshIfNeeded: true)
      Issue.record("expected transport error")
    } catch {
      #expect(error is URLError || ErrorMapper.map(error) is OpenRouterError)
    }
  }

  @Test func modelsMatchingFiltersUseCases() async throws {
    let models = [
      OpenRouterModel(
        id: "a:free",
        capabilities: .init(toolCalling: true, reasoning: true),
        isFree: true,
        isCatalogBacked: true
      ),
      OpenRouterModel(
        id: "b:free",
        capabilities: .init(toolCalling: false),
        isFree: true,
        isCatalogBacked: true
      ),
      OpenRouterModel(
        id: "c/paid",
        capabilities: .init(toolCalling: true),
        isFree: false,
        isCatalogBacked: true
      ),
    ]
    let catalog = OpenRouterModelCatalog(
      client: OpenRouterClient(configuration: .init(auth: .proxied(headers: [:])))
    )
    await catalog.seed(models)
    let free = await catalog.freeModels()
    #expect(free.count == 2)
    let agents = await catalog.models(for: .freeAgent)
    #expect(agents.map(\.id) == ["a:free"])
    let byQuery = await catalog.models(matching: ModelFilter(query: "paid"))
    #expect(byQuery.map(\.id) == ["c/paid"])
  }

  @Test func refreshTTLReturnsCachedWithoutNetwork() async throws {
    final class CountingTransport: HTTPTransport, @unchecked Sendable {
      var hits = 0
      func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        hits += 1
        let body = Data(#"{"data":[{"id":"x","name":"X"}]}"#.utf8)
        let resp = HTTPURLResponse(
          url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil
        )!
        return (body, resp)
      }
      func bytes(for request: URLRequest) async throws -> (AsyncThrowingStream<UInt8, Error>, URLResponse) {
        throw URLError(.badServerResponse)
      }
    }
    let transport = CountingTransport()
    let client = OpenRouterClient(
      configuration: .init(auth: .apiKey("k"), baseURL: URL(string: "https://openrouter.ai/api/v1")!),
      transport: transport
    )
    let catalog = OpenRouterModelCatalog(client: client, cacheTTL: 3600)
    _ = try await catalog.refresh(force: true)
    _ = try await catalog.refresh(force: false)
    #expect(transport.hits == 1)
  }
}
