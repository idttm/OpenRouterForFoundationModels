import CoreGraphics
import Foundation
import FoundationModels
import ImageIO
import OpenRouterAPI
import UniformTypeIdentifiers

// MARK: - Transcript segments → message content

extension RequestBuilder {
  /// Flatten text / structure segments; skip attachments and custom segments.
  static func text(of segments: [Transcript.Segment], separator: String = "\n") -> String {
    segments.compactMap {
      switch $0 {
      case .text(let t): t.content
      case .structure(let s): s.content.jsonString
      case .attachment, .custom: nil
      @unknown default: nil
      }
    }
    .joined(separator: separator)
  }

  /// Build user message content: plain text, or multipart when images are present.
  static func messageContent(from segments: [Transcript.Segment]) throws -> MessageContent {
    var parts: [ContentPart] = []
    var plain = ""

    for segment in segments {
      switch segment {
      case .text(let t) where !t.content.isEmpty:
        parts.append(.text(text: t.content))
        plain += t.content
      case .text:
        break
      case .structure(let s):
        let json = s.content.jsonString
        parts.append(.text(text: json))
        plain += json
      case .attachment(let a):
        switch a.content {
        case .image(let image):
          let dataURL = try imageDataURL(cgImage: image.cgImage, orientation: image.orientation)
          parts.append(.imageURL(url: dataURL, detail: nil))
        @unknown default:
          break
        }
      case .custom(let custom):
        let rendered = String(describing: custom)
        if !rendered.isEmpty {
          parts.append(.text(text: rendered))
          plain += rendered
        }
      @unknown default:
        break
      }
    }

    let hasImage = parts.contains {
      if case .imageURL = $0 { return true }
      return false
    }
    if hasImage {
      return .parts(parts)
    }
    return .text(plain)
  }

  /// Soft-capability path: collapse multipart content to text-only (drop images).
  static func stripImages(_ message: Message) -> Message {
    guard case .parts(let parts)? = message.content else { return message }
    let textOnly = parts.compactMap { part -> String? in
      if case .text(let t) = part { return t }
      return nil
    }.joined()
    var copy = message
    copy.content = .text(textOnly)
    return copy
  }

  // MARK: Image encoding

  private static func imageDataURL(
    cgImage: CGImage,
    orientation: CGImagePropertyOrientation
  ) throws -> String {
    // v0.1: encode raw bitmap; orientation is expected to be applied upstream.
    _ = orientation
    let data = try pngData(from: cgImage)
    return "data:image/png;base64,\(data.base64EncodedString())"
  }

  private static func pngData(from image: CGImage) throws -> Data {
    let data = NSMutableData()
    guard
      let dest = CGImageDestinationCreateWithData(
        data, UTType.png.identifier as CFString, 1, nil
      )
    else {
      throw OpenRouterError.upstream(message: "Could not encode image as PNG.")
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
      throw OpenRouterError.upstream(message: "Could not finalize PNG encoding.")
    }
    return data as Data
  }
}
