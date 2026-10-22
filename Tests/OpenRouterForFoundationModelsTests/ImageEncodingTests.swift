import CoreGraphics
import Foundation
import FoundationModels
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import OpenRouterAPI
@_spi(Testing) @testable import OpenRouterForFoundationModels

/// Images are scaled, sent as JPEG or PNG, and encoded once per content.
@Suite struct ImageEncodingTests {
  // MARK: - Fixtures

  /// An opaque bitmap with a two-colour pattern (so JPEG has something to encode).
  private func bitmap(width: Int, height: Int, alpha: Bool = false) throws -> CGImage {
    let info = alpha ? CGImageAlphaInfo.premultipliedLast : CGImageAlphaInfo.noneSkipLast
    let context = try #require(
      CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | info.rawValue
      )
    )
    context.setFillColor(CGColor(red: 0.1, green: 0.4, blue: 0.8, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(CGColor(red: 0.9, green: 0.7, blue: 0.1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height / 3))
    return try #require(context.makeImage())
  }

  /// A bitmap round-tripped through JPEG, so ImageIO reports a JPEG source.
  private func jpegSourced(width: Int, height: Int) throws -> CGImage {
    let data = NSMutableData()
    let destination = try #require(
      CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
    )
    CGImageDestinationAddImage(destination, try bitmap(width: width, height: height), nil)
    #expect(CGImageDestinationFinalize(destination))
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
  }

  private struct Decoded {
    let mime: String
    let width: Int
    let height: Int
  }

  private func decode(_ dataURL: String) throws -> Decoded {
    let comma = try #require(dataURL.firstIndex(of: ","))
    let header = String(dataURL[..<comma])
    let payload = try #require(Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...])))
    let source = try #require(CGImageSourceCreateWithData(payload as CFData, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let mime = header.replacingOccurrences(of: "data:", with: "").replacingOccurrences(of: ";base64", with: "")
    return Decoded(mime: mime, width: image.width, height: image.height)
  }

  private func imageURLs(in body: Data) throws -> [String] {
    try SessionFixture.messages(body).flatMap { message -> [String] in
      guard let parts = message["content"] as? [[String: Any]] else { return [] }
      return parts.compactMap { ($0["image_url"] as? [String: Any])?["url"] as? String }
    }
  }

  private func content(
    _ image: CGImage,
    _ encoding: OpenRouterImageEncoding
  ) throws -> String {
    let attachment = Transcript.AttachmentSegment(content: .image(Transcript.ImageAttachment(image)))
    let content = try RequestBuilder.messageContent(from: [.attachment(attachment)], images: encoding)
    guard case .parts(let parts) = content, case .imageURL(let url, _)? = parts.first else {
      throw SessionFixture.Failure(description: "no image part")
    }
    return url
  }

  private func isolated(_ base: OpenRouterImageEncoding = .default) -> (OpenRouterImageEncoding, ImageEncodingCache) {
    let cache = ImageEncodingCache()
    var encoding = base
    encoding.cache = cache
    return (encoding, cache)
  }

  // MARK: - Through a session

  @Test func largeImageIsSentDownscaledAsJPEG() async throws {
    let (encoding, cache) = isolated()
    let transport = ScriptedOpenRouterTransport(replies: [SessionFixture.textReply(["seen"])])
    let session = LanguageModelSession(
      model: SessionFixture.model(
        id: "fixture/vision",
        transport: transport,
        vision: true,
        options: OpenRouterRequestOptions(retry: .disabled, images: encoding)
      )
    )
    let photo = try bitmap(width: 3000, height: 2000)

    _ = try await session.respond {
      "Describe this."
      Attachment(photo)
    }

    let urls = try imageURLs(in: try #require(await transport.requestBodies.first))
    #expect(urls.count == 1)
    let decoded = try decode(try #require(urls.first))
    #expect(decoded.mime == "image/jpeg")
    #expect(decoded.width == 1568)
    #expect(decoded.height == 1045)
    #expect(cache.encodeCount == 1)
  }

  @Test func sameImageIsEncodedOnceAcrossTurnsAndCopies() async throws {
    let (encoding, cache) = isolated()
    let transport = ScriptedOpenRouterTransport(replies: [
      SessionFixture.textReply(["one"]),
      SessionFixture.textReply(["two"]),
    ])
    let session = LanguageModelSession(
      model: SessionFixture.model(
        id: "fixture/vision",
        transport: transport,
        vision: true,
        options: OpenRouterRequestOptions(retry: .disabled, images: encoding)
      )
    )
    let first = try bitmap(width: 2000, height: 1000)
    // A different CGImage object with the same pixels.
    let copy = try bitmap(width: 2000, height: 1000)

    _ = try await session.respond {
      "First look."
      Attachment(first)
    }
    _ = try await session.respond {
      "Again."
      Attachment(copy)
    }

    let bodies = await transport.requestBodies
    let urls = try bodies.flatMap { try imageURLs(in: $0) }
    // The first turn's image is replayed as history in the second request.
    #expect(urls.count == 3)
    #expect(Set(urls).count == 1)
    #expect(cache.encodeCount == 1, "the same pixels were encoded \(cache.encodeCount) times")
    #expect(cache.hitCount == 2)
  }

  // MARK: - Formats

  @Test func smallBitmapStaysLosslessPNG() throws {
    let (encoding, _) = isolated()
    let decoded = try decode(try content(try bitmap(width: 64, height: 48, alpha: true), encoding))
    #expect(decoded.mime == "image/png")
    #expect(decoded.width == 64)
    #expect(decoded.height == 48)
  }

  @Test func largeBitmapWithinTheCapIsJPEGAtFullSize() throws {
    let (encoding, _) = isolated()
    let decoded = try decode(try content(try bitmap(width: 1200, height: 900, alpha: true), encoding))
    #expect(decoded.mime == "image/jpeg")
    #expect(decoded.width == 1200)
    #expect(decoded.height == 900)
  }

  @Test func photoSourceIsSentAsJPEGEvenWhenSmall() throws {
    let (encoding, _) = isolated()
    let decoded = try decode(try content(try jpegSourced(width: 200, height: 100), encoding))
    #expect(decoded.mime == "image/jpeg")
    #expect(decoded.width == 200)
  }

  @Test func originalPolicyKeepsFullSizePNG() throws {
    let (encoding, _) = isolated(.original)
    let decoded = try decode(try content(try bitmap(width: 1800, height: 40), encoding))
    #expect(decoded.mime == "image/png")
    #expect(decoded.width == 1800)
    #expect(decoded.height == 40)
  }

  @Test func settingsArePartOfTheCacheKey() throws {
    let image = try bitmap(width: 1600, height: 800)
    let scaled = ImageEncoder.digest(of: image, orientation: .up, encoding: .default)
    let original = ImageEncoder.digest(of: image, orientation: .up, encoding: .original)
    let rotated = ImageEncoder.digest(of: image, orientation: .right, encoding: .default)
    #expect(scaled != nil)
    #expect(scaled != original)
    #expect(scaled != rotated)
    #expect(scaled == ImageEncoder.digest(of: try bitmap(width: 1600, height: 800), orientation: .up, encoding: .default))
  }

  @Test func targetSizeFitsTheLongEdge() {
    let cases: [(width: Int, height: Int, cap: Int?, expected: [Int])] = [
      (3000, 2000, 1568, [1568, 1045]),
      (1000, 4000, 1568, [392, 1568]),
      (100, 50, 1568, [100, 50]),
      (5000, 10, nil, [5000, 10]),
    ]
    for item in cases {
      let size = ImageEncoder.targetSize(width: item.width, height: item.height, maxLongEdge: item.cap)
      #expect([size.width, size.height] == item.expected, "\(item.width)×\(item.height)")
    }
  }

  @Test func cacheEvictsTheLeastRecentlyUsed() {
    let cache = ImageEncodingCache(capacity: 2, maxBytes: 1_000)
    cache.store("a", for: Data([1]))
    cache.store("b", for: Data([2]))
    #expect(cache.value(for: Data([1])) == "a")
    cache.store("c", for: Data([3]))
    #expect(cache.value(for: Data([2])) == nil)
    #expect(cache.value(for: Data([1])) == "a")
    #expect(cache.value(for: Data([3])) == "c")
  }
}
