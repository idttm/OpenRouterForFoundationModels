import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import Synchronization
import UniformTypeIdentifiers

/// The size and format image attachments are sent at.
///
/// With the default (``Format/automatic``):
/// - an image whose long edge exceeds ``maxLongEdge`` is scaled down to it;
/// - photos (JPEG / HEIC sources) and images whose long edge exceeds
///   ``pngMaxLongEdge`` are sent as JPEG at ``jpegQuality`` (transparency is
///   flattened onto white);
/// - other small images stay lossless PNG.
///
/// Orientation is always baked into the pixels. Each image is encoded once:
/// the result is cached by a SHA-256 digest of its pixels, orientation and
/// these settings, so history replayed on every turn and tool round is not
/// encoded again.
public struct OpenRouterImageEncoding: Hashable, Sendable {
  public enum Format: Hashable, Sendable {
    /// JPEG for photos and large images, PNG for small ones.
    case automatic
    /// Always PNG (lossless).
    case png
  }

  /// The longest edge, in pixels, an image is sent at; `nil` keeps the size.
  public var maxLongEdge: Int?
  public var format: Format
  /// JPEG quality, 0…1.
  public var jpegQuality: Double
  /// Non-photo images up to this long edge stay PNG under ``Format/automatic``.
  public var pngMaxLongEdge: Int

  /// Test hook: an isolated cache instead of the shared one.
  var cache: ImageEncodingCache?

  public init(
    maxLongEdge: Int? = 1568,
    format: Format = .automatic,
    jpegQuality: Double = 0.8,
    pngMaxLongEdge: Int = 768
  ) {
    self.maxLongEdge = maxLongEdge
    self.format = format
    self.jpegQuality = jpegQuality
    self.pngMaxLongEdge = pngMaxLongEdge
  }

  /// Long edge 1568 px (what Anthropic and Gemini resize to anyway), JPEG at
  /// 0.8 for photos and large images, PNG up to 768 px.
  public static let `default` = OpenRouterImageEncoding()

  /// Full-size PNG for every image (the 0.1.x behaviour).
  public static let original = OpenRouterImageEncoding(maxLongEdge: nil, format: .png)
}

// MARK: - Encoder

enum ImageEncoder {
  /// The `data:` URL an image is sent as, from the cache when it was encoded before.
  static func dataURL(
    for image: CGImage,
    orientation: CGImagePropertyOrientation,
    encoding: OpenRouterImageEncoding
  ) throws -> String {
    let cache = encoding.cache ?? .shared
    let key = digest(of: image, orientation: orientation, encoding: encoding)
    if let key, let cached = cache.value(for: key) { return cached }
    let url = try encode(image, orientation: orientation, encoding: encoding)
    if let key { cache.store(url, for: key) }
    return url
  }

  static func encode(
    _ image: CGImage,
    orientation: CGImagePropertyOrientation,
    encoding: OpenRouterImageEncoding
  ) throws -> String {
    let oriented = try RequestBuilder.imageWithOrientationApplied(to: image, orientation: orientation)
    let size = targetSize(width: oriented.width, height: oriented.height, maxLongEdge: encoding.maxLongEdge)
    let resized = size.width != oriented.width || size.height != oriented.height

    let sendsPNG: Bool
    switch encoding.format {
    case .png:
      sendsPNG = true
    case .automatic:
      sendsPNG = !isPhoto(image) && max(size.width, size.height) <= encoding.pngMaxLongEdge
    }

    if sendsPNG {
      let output = resized ? try draw(oriented, size: size, opaque: false) : oriented
      return "data:image/png;base64,\(try data(of: output, type: .png, quality: nil).base64EncodedString())"
    }
    let output = resized || hasAlpha(oriented) ? try draw(oriented, size: size, opaque: true) : oriented
    let quality = min(max(encoding.jpegQuality, 0), 1)
    return "data:image/jpeg;base64,\(try data(of: output, type: .jpeg, quality: quality).base64EncodedString())"
  }

  /// Fits `width × height` inside `maxLongEdge`, keeping the aspect ratio.
  static func targetSize(width: Int, height: Int, maxLongEdge: Int?) -> (width: Int, height: Int) {
    let longEdge = max(width, height)
    guard let maxLongEdge, maxLongEdge > 0, longEdge > maxLongEdge else { return (width, height) }
    let scale = Double(maxLongEdge) / Double(longEdge)
    return (
      max(1, Int((Double(width) * scale).rounded())),
      max(1, Int((Double(height) * scale).rounded()))
    )
  }

  // MARK: Private

  private static func isPhoto(_ image: CGImage) -> Bool {
    // The source format of an image decoded through ImageIO; nil for bitmaps.
    guard let source = image.utType, let type = UTType(source as String) else { return false }
    return type.conforms(to: .jpeg) || type.conforms(to: .heic) || type.conforms(to: .heif)
  }

  private static func hasAlpha(_ image: CGImage) -> Bool {
    switch image.alphaInfo {
    case .none, .noneSkipFirst, .noneSkipLast: return false
    default: return true
    }
  }

  /// Redraws `image` at `size` with high-quality interpolation; an opaque
  /// canvas is filled white first (for JPEG).
  private static func draw(_ image: CGImage, size: (width: Int, height: Int), opaque: Bool) throws -> CGImage {
    let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
    guard
      let context = CGContext(
        data: nil,
        width: size.width,
        height: size.height,
        bitsPerComponent: 8,
        bytesPerRow: size.width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | alpha.rawValue
      )
    else {
      throw OpenRouterError.upstream(message: "Could not create an image scaling context.")
    }
    let rect = CGRect(x: 0, y: 0, width: size.width, height: size.height)
    if opaque {
      context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
      context.fill(rect)
    }
    context.interpolationQuality = .high
    context.draw(image, in: rect)
    guard let output = context.makeImage() else {
      throw OpenRouterError.upstream(message: "Could not scale the image.")
    }
    return output
  }

  private static func data(of image: CGImage, type: UTType, quality: Double?) throws -> Data {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
      throw OpenRouterError.upstream(message: "Could not encode the image.")
    }
    var properties: [CFString: Any] = [:]
    if let quality { properties[kCGImageDestinationLossyCompressionQuality] = quality }
    CGImageDestinationAddImage(destination, image, properties.isEmpty ? nil : properties as CFDictionary)
    guard CGImageDestinationFinalize(destination) else {
      throw OpenRouterError.upstream(message: "Could not finalize the image encoding.")
    }
    return data as Data
  }

  /// Digest of the pixels, their layout, the orientation and the settings;
  /// `nil` when the pixels cannot be read (the image is then encoded every time).
  static func digest(
    of image: CGImage,
    orientation: CGImagePropertyOrientation,
    encoding: OpenRouterImageEncoding
  ) -> Data? {
    guard let pixels = image.dataProvider?.data else { return nil }
    var hasher = SHA256()
    let header = [
      image.width, image.height, image.bitsPerComponent, image.bitsPerPixel, image.bytesPerRow,
      Int(image.bitmapInfo.rawValue), Int(orientation.rawValue),
      encoding.maxLongEdge ?? -1, encoding.format == .png ? 1 : 0, encoding.pngMaxLongEdge,
      Int((encoding.jpegQuality * 1000).rounded()),
    ]
    header.withUnsafeBytes { hasher.update(bufferPointer: $0) }
    let length = CFDataGetLength(pixels)
    if length > 0, let bytes = CFDataGetBytePtr(pixels) {
      hasher.update(bufferPointer: UnsafeRawBufferPointer(start: bytes, count: length))
    }
    return Data(hasher.finalize())
  }
}

// MARK: - Cache

/// Encoded images by content digest, least recently used evicted first.
final class ImageEncodingCache: Hashable, Sendable {
  static let shared = ImageEncodingCache()

  private struct State {
    var values: [Data: String] = [:]
    var order: [Data] = []
    var bytes = 0
    var encodes = 0
    var hits = 0
  }

  private let capacity: Int
  private let maxBytes: Int
  private let state = Mutex(State())

  init(capacity: Int = 32, maxBytes: Int = 24 * 1024 * 1024) {
    self.capacity = capacity
    self.maxBytes = maxBytes
  }

  func value(for key: Data) -> String? {
    state.withLock { state in
      guard let value = state.values[key] else { return nil }
      state.hits += 1
      if let index = state.order.firstIndex(of: key) {
        state.order.remove(at: index)
        state.order.append(key)
      }
      return value
    }
  }

  func store(_ value: String, for key: Data) {
    let capacity = capacity
    let maxBytes = maxBytes
    state.withLock { state in
      state.encodes += 1
      if let previous = state.values[key] {
        state.bytes -= previous.utf8.count
        state.order.removeAll { $0 == key }
      }
      state.values[key] = value
      state.order.append(key)
      state.bytes += value.utf8.count
      while state.order.count > 1, state.order.count > capacity || state.bytes > maxBytes {
        let evicted = state.order.removeFirst()
        if let removed = state.values.removeValue(forKey: evicted) {
          state.bytes -= removed.utf8.count
        }
      }
    }
  }

  /// Images encoded and stored so far.
  var encodeCount: Int { state.withLock { $0.encodes } }
  /// Requests served from the cache so far.
  var hitCount: Int { state.withLock { $0.hits } }

  static func == (lhs: ImageEncodingCache, rhs: ImageEncodingCache) -> Bool { lhs === rhs }
  func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}
