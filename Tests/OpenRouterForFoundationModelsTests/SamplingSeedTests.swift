import Foundation
import FoundationModels
import Testing

@testable import OpenRouterAPI
@testable import OpenRouterForFoundationModels

@Suite struct SamplingSeedTests {
  // MARK: - Helpers (private to this suite; mirrored from RequestBuilderTests)

  private func textSeg(_ s: String) -> Transcript.Segment {
    .text(Transcript.TextSegment(content: s))
  }

  private func prompt(_ s: String) -> Transcript.Entry {
    .prompt(Transcript.Prompt(segments: [textSeg(s)], options: GenerationOptions()))
  }

  private func makeRequest(
    generationOptions: GenerationOptions
  ) -> LanguageModelExecutorGenerationRequest {
    LanguageModelExecutorGenerationRequest(
      id: UUID(),
      transcript: Transcript(entries: [prompt("hi")]),
      enabledTools: [],
      schema: nil,
      generationOptions: generationOptions,
      contextOptions: ContextOptions(),
      metadata: [:] as [String: String]
    )
  }

  private var samplingModel: OpenRouterModel {
    OpenRouterModel(
      id: "org/sampling",
      capabilities: .init(samplingParams: true),
      isCatalogBacked: true
    )
  }

  /// Encode the built request and return the JSON `seed` value plus raw text.
  private func jsonSeed(
    for request: ChatCompletionRequest
  ) throws -> (number: NSNumber?, raw: String) {
    let data = try JSONEncoder().encode(request)
    let raw = String(decoding: data, as: UTF8.self)
    let obj =
      try JSONSerialization.jsonObject(with: data) as? [String: Any]
    return (obj?["seed"] as? NSNumber, raw)
  }

  // MARK: - random(top:seed:)

  @Test func randomTopForwardsZeroSeed() throws {
    let opts = GenerationOptions(
      samplingMode: .random(top: 8, seed: 0)
    )
    let built = try RequestBuilder.build(
      from: makeRequest(generationOptions: opts),
      model: samplingModel
    )
    #expect(built.request.seed == 0)
  }

  @Test func randomTopForwardsIntMaxSeedExactly() throws {
    let opts = GenerationOptions(
      samplingMode: .random(top: 8, seed: UInt64(Int.max))
    )
    let built = try RequestBuilder.build(
      from: makeRequest(generationOptions: opts),
      model: samplingModel
    )
    #expect(built.request.seed == Int.max)
    let (number, raw) = try jsonSeed(for: built.request)
    #expect(number?.intValue == Int.max)
    #expect(number?.int64Value == Int64(Int.max))
    #expect(raw.contains("\"seed\":\(Int.max)"))
  }

  @Test func randomTopUnsetSeedRemainsNil() throws {
    let opts = GenerationOptions(
      samplingMode: .random(top: 8, seed: nil)
    )
    let built = try RequestBuilder.build(
      from: makeRequest(generationOptions: opts),
      model: samplingModel
    )
    #expect(built.request.seed == nil)
    let (number, raw) = try jsonSeed(for: built.request)
    #expect(number == nil)
    #expect(!raw.contains("\"seed\""))
  }

  @Test func randomTopOverflowSeedsThrowUnsupportedCapability() throws {
    for seed in [UInt64(Int.max) + 1, UInt64.max] {
      let opts = GenerationOptions(
        samplingMode: .random(top: 8, seed: seed)
      )
      let req = makeRequest(generationOptions: opts)
      do {
        _ = try RequestBuilder.build(from: req, model: samplingModel)
        Issue.record("expected OpenRouterError.unsupportedCapability for seed \(seed)")
      } catch let error as OpenRouterError {
        guard case .unsupportedCapability = error else {
          Issue.record("expected .unsupportedCapability, got \(error) for seed \(seed)")
          continue
        }
      }
    }
  }

  // MARK: - random(probabilityThreshold:seed:)

  @Test func randomThresholdForwardsZeroSeed() throws {
    let opts = GenerationOptions(
      samplingMode: .random(probabilityThreshold: 0.9, seed: 0)
    )
    let built = try RequestBuilder.build(
      from: makeRequest(generationOptions: opts),
      model: samplingModel
    )
    #expect(built.request.seed == 0)
  }

  @Test func randomThresholdForwardsIntMaxSeedExactly() throws {
    let opts = GenerationOptions(
      samplingMode: .random(probabilityThreshold: 0.9, seed: UInt64(Int.max))
    )
    let built = try RequestBuilder.build(
      from: makeRequest(generationOptions: opts),
      model: samplingModel
    )
    #expect(built.request.seed == Int.max)
    let (number, raw) = try jsonSeed(for: built.request)
    #expect(number?.intValue == Int.max)
    #expect(number?.int64Value == Int64(Int.max))
    #expect(raw.contains("\"seed\":\(Int.max)"))
  }

  @Test func randomThresholdUnsetSeedRemainsNil() throws {
    let opts = GenerationOptions(
      samplingMode: .random(probabilityThreshold: 0.9, seed: nil)
    )
    let built = try RequestBuilder.build(
      from: makeRequest(generationOptions: opts),
      model: samplingModel
    )
    #expect(built.request.seed == nil)
    let (number, raw) = try jsonSeed(for: built.request)
    #expect(number == nil)
    #expect(!raw.contains("\"seed\""))
  }

  @Test func randomThresholdOverflowSeedsThrowUnsupportedCapability() throws {
    for seed in [UInt64(Int.max) + 1, UInt64.max] {
      let opts = GenerationOptions(
        samplingMode: .random(probabilityThreshold: 0.9, seed: seed)
      )
      let req = makeRequest(generationOptions: opts)
      do {
        _ = try RequestBuilder.build(from: req, model: samplingModel)
        Issue.record("expected OpenRouterError.unsupportedCapability for seed \(seed)")
      } catch let error as OpenRouterError {
        guard case .unsupportedCapability = error else {
          Issue.record("expected .unsupportedCapability, got \(error) for seed \(seed)")
          continue
        }
      }
    }
  }
}
