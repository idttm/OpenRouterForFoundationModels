import CoreGraphics
import Foundation
import FoundationModels
import ImageIO
import Testing

@testable import OpenRouterAPI
@testable import OpenRouterForFoundationModels

@Suite struct ImageOrientationTests {
  private struct Pixel: Equatable {
    let red: UInt8
    let green: UInt8
    let blue: UInt8
    let alpha: UInt8

    init(_ red: UInt8, _ green: UInt8, _ blue: UInt8, _ alpha: UInt8 = 255) {
      self.red = red
      self.green = green
      self.blue = blue
      self.alpha = alpha
    }
  }

  private enum TestError: Error {
    case invalidMessageContent
    case invalidDataURL
    case invalidImageData
    case invalidBitmapContext
  }

  // Top-to-bottom source pixels. The non-square shape and unique colors make
  // rotations, mirrors, transposes, and dimension swaps observable.
  private let sourcePixels: [[Pixel]] = [
    [Pixel(255, 0, 0), Pixel(0, 255, 0), Pixel(0, 0, 255)],
    [Pixel(255, 255, 0), Pixel(255, 0, 255), Pixel(0, 255, 255)],
  ]

  @Test func upPreservesSourcePixelsAndDimensions() throws {
    let exported = try exportedImage(for: .up)

    #expect(exported.width == 3)
    #expect(exported.height == 2)
    let actual = try pixels(of: exported)
    let expected = sourcePixels.flatMap { $0 }
    #expect(actual == expected)
  }

  @Test func allExifOrientationsBakePixelsAndDimensionsIntoPNG() throws {
    let cases: [(CGImagePropertyOrientation, Int, Int, [[Pixel]])] = [
      (.up, 3, 2, [
        [sourcePixels[0][0], sourcePixels[0][1], sourcePixels[0][2]],
        [sourcePixels[1][0], sourcePixels[1][1], sourcePixels[1][2]],
      ]),
      (.upMirrored, 3, 2, [
        [sourcePixels[0][2], sourcePixels[0][1], sourcePixels[0][0]],
        [sourcePixels[1][2], sourcePixels[1][1], sourcePixels[1][0]],
      ]),
      (.down, 3, 2, [
        [sourcePixels[1][2], sourcePixels[1][1], sourcePixels[1][0]],
        [sourcePixels[0][2], sourcePixels[0][1], sourcePixels[0][0]],
      ]),
      (.downMirrored, 3, 2, [
        [sourcePixels[1][0], sourcePixels[1][1], sourcePixels[1][2]],
        [sourcePixels[0][0], sourcePixels[0][1], sourcePixels[0][2]],
      ]),
      (.leftMirrored, 2, 3, [
        [sourcePixels[0][0], sourcePixels[1][0]],
        [sourcePixels[0][1], sourcePixels[1][1]],
        [sourcePixels[0][2], sourcePixels[1][2]],
      ]),
      (.right, 2, 3, [
        [sourcePixels[1][0], sourcePixels[0][0]],
        [sourcePixels[1][1], sourcePixels[0][1]],
        [sourcePixels[1][2], sourcePixels[0][2]],
      ]),
      (.rightMirrored, 2, 3, [
        [sourcePixels[1][2], sourcePixels[0][2]],
        [sourcePixels[1][1], sourcePixels[0][1]],
        [sourcePixels[1][0], sourcePixels[0][0]],
      ]),
      (.left, 2, 3, [
        [sourcePixels[0][2], sourcePixels[1][2]],
        [sourcePixels[0][1], sourcePixels[1][1]],
        [sourcePixels[0][0], sourcePixels[1][0]],
      ]),
    ]

    for (orientation, width, height, expectedRows) in cases {
      let exported = try exportedImage(for: orientation)
      #expect(exported.width == width)
      #expect(exported.height == height)
      let actual = try pixels(of: exported)
      let expected = expectedRows.flatMap { $0 }
      #expect(actual == expected, "EXIF orientation: \(orientation.rawValue)")
    }
  }

  private func sourceImage() throws -> CGImage {
    let width = sourcePixels[0].count
    let height = sourcePixels.count
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo(
      rawValue: CGBitmapInfo.byteOrder32Big.rawValue
        | CGImageAlphaInfo.premultipliedLast.rawValue
    )
    guard
      let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo.rawValue
      )
    else {
      throw TestError.invalidBitmapContext
    }

    // Draw in top-to-bottom fixture coordinates while Core Graphics uses a
    // lower-left origin. Readback draws without a transform to preserve pixel rows.
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: 1, y: -1)
    context.interpolationQuality = .none
    for (row, pixels) in sourcePixels.enumerated() {
      for (column, pixel) in pixels.enumerated() {
        context.setFillColor(
          red: CGFloat(pixel.red) / 255,
          green: CGFloat(pixel.green) / 255,
          blue: CGFloat(pixel.blue) / 255,
          alpha: CGFloat(pixel.alpha) / 255
        )
        context.fill(CGRect(x: column, y: row, width: 1, height: 1))
      }
    }
    guard let image = context.makeImage() else {
      throw TestError.invalidImageData
    }
    return image
  }

  private func exportedImage(
    for orientation: CGImagePropertyOrientation
  ) throws -> CGImage {
    let attachment = Transcript.AttachmentSegment(
      content: .image(
        Transcript.ImageAttachment(try sourceImage(), orientation: orientation)
      )
    )
    let content = try RequestBuilder.messageContent(from: [.attachment(attachment)])
    guard case .parts(let parts) = content,
          let first = parts.first,
          case .imageURL(let dataURL, _) = first
    else {
      throw TestError.invalidMessageContent
    }

    guard let comma = dataURL.firstIndex(of: ",") else {
      throw TestError.invalidDataURL
    }
    let encoded = String(dataURL[dataURL.index(after: comma)...])
    guard let data = Data(base64Encoded: encoded),
          let source = CGImageSourceCreateWithData(data as CFData, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else {
      throw TestError.invalidImageData
    }
    return image
  }

  private func pixels(of image: CGImage) throws -> [Pixel] {
    let width = image.width
    let height = image.height
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo(
      rawValue: CGBitmapInfo.byteOrder32Big.rawValue
        | CGImageAlphaInfo.premultipliedLast.rawValue
    )
    guard
      let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo.rawValue
      )
    else {
      throw TestError.invalidBitmapContext
    }

    context.interpolationQuality = .none
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    guard let data = context.data else {
      throw TestError.invalidImageData
    }

    let bytes = data.assumingMemoryBound(to: UInt8.self)
    return (0..<(width * height)).map { index in
      let offset = index * 4
      return Pixel(bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3])
    }
  }
}
