import Foundation
import FoundationModels
import Testing
import UniformTypeIdentifiers

@testable import OpenRouterAPI
@testable import OpenRouterForFoundationModels

#if canImport(FoundationModels, _version: 2.1.14)
/// The 27.2 SDKs add `Transcript.Entry.data` and `Transcript.Attachment.data`.
/// Plain text and JSON reach the model as text where the entry stands; other
/// content and unknown kinds throw instead of vanishing from the request.
/// Each test that builds the new cases needs OS 27.2; Swift Testing does not
/// allow `@available` on the suite itself.
@Suite struct TranscriptDataEntryTests {
  private let model = OpenRouterModel(
    id: "org/tools",
    capabilities: .init(toolCalling: true, guidedGeneration: true),
    isCatalogBacked: true
  )

  private func text(_ value: String) -> Transcript.Segment {
    .text(Transcript.TextSegment(content: value))
  }

  private func prompt(_ value: String) -> Transcript.Entry {
    .prompt(Transcript.Prompt(segments: [text(value)], options: GenerationOptions()))
  }

  private func instructions(_ value: String) -> Transcript.Entry {
    .instructions(Transcript.Instructions(segments: [text(value)], toolDefinitions: []))
  }

  private func response(_ value: String) -> Transcript.Entry {
    .response(Transcript.Response(segments: [text(value)]))
  }

  @available(iOS 27.2, macOS 27.2, visionOS 27.2, watchOS 27.2, *)
  private func dataEntry(_ type: UTType, _ content: String) -> Transcript.Entry {
    .data(Transcript.DataEntry(contentType: type, content: Data(content.utf8)))
  }

  @available(iOS 27.2, macOS 27.2, visionOS 27.2, watchOS 27.2, *)
  private func dataPrompt(_ type: UTType, _ content: Data) -> Transcript.Entry {
    let attachment = Transcript.AttachmentSegment(
      content: .data(Transcript.DataAttachment(contentType: type, content: content))
    )
    return .prompt(
      Transcript.Prompt(
        segments: [text("Read this: "), .attachment(attachment)],
        options: GenerationOptions()
      )
    )
  }

  private func messages(_ entries: [Transcript.Entry]) throws -> [Message] {
    let request = LanguageModelExecutorGenerationRequest(
      id: UUID(),
      transcript: Transcript(entries: entries),
      enabledTools: [],
      schema: nil,
      generationOptions: GenerationOptions(),
      contextOptions: ContextOptions(),
      metadata: [:] as [String: String]
    )
    return try RequestBuilder.build(from: request, model: model).request.messages
  }

  private func unsupportedContent(
    _ entries: [Transcript.Entry]
  ) throws -> LanguageModelError.UnsupportedTranscriptContent {
    let error = try #require(throws: LanguageModelError.self) { try messages(entries) }
    guard case .unsupportedTranscriptContent(let content) = error else {
      Issue.record("expected unsupportedTranscriptContent, got \(error)")
      throw error
    }
    return content
  }

  @available(iOS 27.2, macOS 27.2, visionOS 27.2, watchOS 27.2, *)
  @Test func aTranscriptWithoutDataBuildsTheSameMessagesAsBefore() throws {
    // The entries of RequestBuilderTests.mapsInstructionsPromptAndResponse, compared whole.
    let built = try messages([
      instructions("You are helpful."),
      prompt("Hello"),
      response("Hi there"),
      prompt("Again"),
    ])
    #expect(built == [.system("You are helpful."), .user("Hello"), .assistant("Hi there"), .user("Again")])
  }

  @available(iOS 27.2, macOS 27.2, visionOS 27.2, watchOS 27.2, *)
  @Test func aPlainTextDataEntryJoinsTheAssistantMessageItFollows() throws {
    let built = try messages([
      instructions("You are helpful."),
      prompt("Hello"),
      response("Hi there"),
      dataEntry(.plainText, "Saved note: buy milk"),
      prompt("Again"),
    ])
    #expect(
      built == [
        .system("You are helpful."),
        .user("Hello"),
        .assistant("Hi there\n\nSaved note: buy milk"),
        .user("Again"),
      ])
  }

  @available(iOS 27.2, macOS 27.2, visionOS 27.2, watchOS 27.2, *)
  @Test func aJSONDataEntryAfterAPromptIsAnAssistantMessageInItsPlace() throws {
    let json = #"{"city":"Paris","days":3}"#
    let built = try messages([
      prompt("Plan a trip"),
      dataEntry(.json, json),
      prompt("Make it shorter"),
    ])
    #expect(built == [.user("Plan a trip"), .assistant(json), .user("Make it shorter")])
  }

  @available(iOS 27.2, macOS 27.2, visionOS 27.2, watchOS 27.2, *)
  @Test func otherDataEntryContentThrowsUnsupportedTranscriptContent() throws {
    let pdf = Transcript.Entry.data(
      Transcript.DataEntry(contentType: .pdf, content: Data("%PDF-1.7".utf8))
    )
    let content = try unsupportedContent([prompt("Hi"), pdf])
    #expect(content.unsupportedContent == [pdf])
    #expect(content.debugDescription.contains(UTType.pdf.identifier))
    #expect(content.metadata[OpenRouterErrorMetadata.underlyingError] is OpenRouterError)

    let notUTF8 = Transcript.Entry.data(
      Transcript.DataEntry(contentType: .plainText, content: Data([0xFF, 0xFE, 0xFD]))
    )
    #expect(try unsupportedContent([prompt("Hi"), notUTF8]).unsupportedContent == [notUTF8])
  }

  @available(iOS 27.2, macOS 27.2, visionOS 27.2, watchOS 27.2, *)
  @Test func aTextDataAttachmentIsSentAsPromptText() throws {
    let built = try messages([dataPrompt(.json, Data(#"{"a":1}"#.utf8))])
    #expect(built == [.user(#"Read this: {"a":1}"#)])
  }

  @available(iOS 27.2, macOS 27.2, visionOS 27.2, watchOS 27.2, *)
  @Test func anotherDataAttachmentThrowsUnsupportedTranscriptContent() throws {
    let prompt = dataPrompt(.pdf, Data("%PDF-1.7".utf8))
    #expect(try unsupportedContent([prompt]).unsupportedContent == [prompt])
  }
}
#endif
