import CoreGraphics
import Foundation
import FoundationModels
import ImageIO
import OpenRouterAPI
import UniformTypeIdentifiers

// MARK: - Transcript segments → message content

extension RequestBuilder {
  /// Flatten text / structure segments; skip attachments.
  static func text(of segments: [Transcript.Segment], separator: String = "\n") -> String {
    segments.compactMap {
      switch $0 {
      case .text(let t): t.content
      case .structure(let s): s.content.jsonString
      case .attachment: nil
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
    let image = try imageWithOrientationApplied(to: cgImage, orientation: orientation)
    let data = try pngData(from: image)
    return "data:image/png;base64,\(data.base64EncodedString())"
  }

  /// Returns an image whose pixels are already in the requested display orientation.
  ///
  /// `Transcript.ImageAttachment` keeps the image pixels and orientation as separate
  /// values. OpenRouter receives a PNG data URL and does not receive that separate
  /// metadata, so the EXIF orientation must be baked into the bitmap before encoding.
  /// The `.up` fast path preserves the source image and its dimensions exactly.
  private static func imageWithOrientationApplied(
    to image: CGImage,
    orientation: CGImagePropertyOrientation
  ) throws -> CGImage {
    guard orientation != .up else { return image }

    let sourceWidth = image.width
    let sourceHeight = image.height
    let swapsDimensions: Bool
    switch orientation {
    case .leftMirrored, .right, .rightMirrored, .left:
      swapsDimensions = true
    case .up, .upMirrored, .down, .downMirrored:
      swapsDimensions = false
    @unknown default:
      return image
    }

    let outputWidth = swapsDimensions ? sourceHeight : sourceWidth
    let outputHeight = swapsDimensions ? sourceWidth : sourceHeight
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo(
      rawValue: CGBitmapInfo.byteOrder32Big.rawValue
        | CGImageAlphaInfo.premultipliedLast.rawValue
    )
    guard
      let context = CGContext(
        data: nil,
        width: outputWidth,
        height: outputHeight,
        bitsPerComponent: 8,
        bytesPerRow: outputWidth * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo.rawValue
      )
    else {
      throw OpenRouterError.upstream(message: "Could not create an image orientation context.")
    }

    // These transforms map the source image's lower-left Core Graphics coordinate
    // space to the display orientation described by CGImagePropertyOrientation.
    // They are the continuous-coordinate form of the EXIF 1–8 pixel mappings:
    // up, up-mirrored, down, down-mirrored, transpose, rotate-CW, transverse,
    // and rotate-CCW respectively.
    let width = CGFloat(sourceWidth)
    let height = CGFloat(sourceHeight)
    let transform: CGAffineTransform
    switch orientation {
    case .upMirrored:
      transform = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: width, ty: 0)
    case .down:
      transform = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: width, ty: height)
    case .downMirrored:
      transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: height)
    case .leftMirrored:
      transform = CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: height, ty: width)
    case .right:
      transform = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: width)
    case .rightMirrored:
      transform = CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
    case .left:
      transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)
    case .up:
      transform = .identity
    @unknown default:
      transform = .identity
    }

    context.interpolationQuality = .none
    context.concatenate(transform)
    context.draw(
      image,
      in: CGRect(x: 0, y: 0, width: width, height: height)
    )
    guard let oriented = context.makeImage() else {
      throw OpenRouterError.upstream(message: "Could not apply image orientation.")
    }
    return oriented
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
