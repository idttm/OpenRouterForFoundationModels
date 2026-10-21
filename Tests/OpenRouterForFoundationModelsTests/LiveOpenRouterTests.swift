import Foundation
import FoundationModels
import Testing

@testable import OpenRouterAPI
@testable import OpenRouterForFoundationModels

/// Live checks against OpenRouter. Skipped unless `OPENROUTER_API_KEY` is set.
///
/// Prefer **free / zero-priced** models for chat so CI and local runs stay cheap.
///
/// ```sh
/// OPENROUTER_API_KEY=sk-or-… swift test --filter LiveOpenRouter
/// ```
///
/// Never commit API keys.
@Suite(
  "LiveOpenRouter",
  .serialized,
  .enabled(
    if: ProcessInfo.processInfo.environment["OPENROUTER_API_KEY"]?
      .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
    "Set OPENROUTER_API_KEY to run live tests."
  )
)
struct LiveOpenRouterTests {
  /// Prefer small free chat models; skip routers / non-chat free rows when possible.
  private static let preferredFreeIDs: [String] = [
    "google/gemma-4-26b-a4b-it:free",
    "google/gemma-4-31b-it:free",
    "openai/gpt-oss-20b:free",
    "nvidia/nemotron-nano-9b-v2:free",
    "nvidia/nemotron-3-nano-30b-a3b:free",
    "qwen/qwen3-next-80b-a3b-instruct:free",
    "tencent/hy3:free",
    "poolside/laguna-xs-2.1:free",
    "openrouter/free",
  ]

  private static var apiKey: String? {
    let k = ProcessInfo.processInfo.environment["OPENROUTER_API_KEY"]?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard let k, !k.isEmpty else { return nil }
    return k
  }

  private func requireKey() throws -> String {
    guard let key = Self.apiKey else {
      throw SkipError.missingKey
    }
    return key
  }

  enum SkipError: Error, CustomStringConvertible {
    case missingKey
    var description: String {
      "Set OPENROUTER_API_KEY to run live tests (skipped)."
    }
  }

  /// Catalog free models ordered: preferred free ids first, then remaining free (non-router).
  private func cheapChatCandidates(from catalog: OpenRouterModelCatalog) async -> [OpenRouterModel] {
    let free = await catalog.freeModels()
    var byID = Dictionary(uniqueKeysWithValues: free.map { ($0.id, $0) })
    var ordered: [OpenRouterModel] = []
    for id in Self.preferredFreeIDs {
      if let m = byID.removeValue(forKey: id) {
        ordered.append(m)
      }
    }
    // Remaining free chat-ish models (skip pure media previews when possible).
    let rest = byID.values
      .filter { m in
        let id = m.id.lowercased()
        if id.contains("lyria") || id.contains("content-safety") { return false }
        return true
      }
      .sorted { $0.id < $1.id }
    ordered.append(contentsOf: rest)
    return ordered
  }

  @Test func liveCatalogRefreshAndFreeFilter() async throws {
    let key = try requireKey()
    let catalog = try OpenRouterModelCatalog(auth: .apiKey(key))
    let all = try await catalog.refresh(force: true)
    #expect(all.count > 10)

    let free = await catalog.freeModels()
    #expect(free.count >= 1)

    let agents = await catalog.models(for: .freeAgent)
    _ = agents

    let cheap = await cheapChatCandidates(from: catalog)
    #expect(!cheap.isEmpty)

    if let first = cheap.first {
      let resolved = try await catalog.resolve(id: first.id)
      #expect(resolved.isCatalogBacked)
      #expect(resolved.isFree)
    }
  }

  @Test func liveResolveUnknownIdSoft() async throws {
    let key = try requireKey()
    let catalog = try OpenRouterModelCatalog(auth: .apiKey(key))
    _ = try await catalog.refresh(force: true)
    let soft = try await catalog.resolveIfPresent(id: "definitely/not-a-real-model-xyz:free")
    #expect(!soft.isCatalogBacked)
    #expect(soft.isFree)
  }

  @Test func liveListModelsHTTPClient() async throws {
    let key = try requireKey()
    let client = OpenRouterClient(
      configuration: .init(auth: .apiKey(key), baseURL: OpenRouterLanguageModel.defaultBaseURL)
    )
    let models = try await client.listModels()
    #expect(models.count > 10)
  }

  /// Streams against free models only; tries a few candidates if one 500s upstream.
  @Test func liveStreamChatCheapFreeModels() async throws {
    let key = try requireKey()
    let catalog = try OpenRouterModelCatalog(auth: .apiKey(key))
    _ = try await catalog.refresh(force: true)
    let candidates = await cheapChatCandidates(from: catalog)
    #expect(!candidates.isEmpty)

    var lastError: String?
    var successModel: String?

    // Cap attempts so flaky free tier does not run forever.
    for pick in candidates.prefix(5) {
      let model = OpenRouterLanguageModel(
        catalogModel: pick,
        auth: .apiKey(key),
        reasoning: .disabled,
        applySuggestedReasoning: false,
        plugins: [],
        appAttribution: .init(referer: "https://github.com/test", title: "UnitTest-Cheap"),
        strictCapabilities: false
      )

      let session = LanguageModelSession(
        model: model,
        tools: [],
        instructions: "Reply with exactly one short English word."
      )

      var text = ""
      do {
        for try await partial in session.streamResponse(to: "Say hi") {
          text = partial.content
        }
        if !text.isEmpty {
          successModel = pick.id
          break
        }
        lastError = "empty response from \(pick.id)"
      } catch {
        lastError = "\(pick.id): \(String(describing: error))"
        // try next free model
      }
    }

    // Free tier is enough if any candidate streams a non-empty answer.
    #expect(
      successModel != nil,
      Comment(
        rawValue:
          "All free/cheap stream attempts failed (upstream free tier). Last: \(lastError ?? "none")"
      )
    )
  }

  @Test func liveRejectsAPIKeyWithEvilBaseURL() throws {
    let key = try requireKey()
    let evil = URL(string: "https://example.com/v1")!
    #expect(throws: OpenRouterError.self) {
      try EndpointPolicy.validateBaseURL(evil, for: .apiKey(key))
    }
  }
}
