import AppKit
import SnapshotTesting

/// How screen snapshots are compared with their baselines in `__Snapshots__`, in both the
/// in-process window snapshots and the panel screenshots.
///
/// The limit is a number of pixels, not a share of the image, so it means the same on a small
/// card and on a full window: a missing 32×32 icon fails everywhere. A share of the image would
/// not do that: swift-snapshot-testing's `precision: 0.995` lets about 4,900 pixels of a
/// 960×1028 screenshot change.
enum ScreenComparison {
  /// The most pixels that may change before a snapshot fails. Two renders of the same screen on
  /// one machine are identical, so this only absorbs a stray anti-aliased edge.
  static let maxChangedPixels = 16
  /// How far a colour channel (0–255) may move before its pixel counts as changed. This ignores
  /// rounding in the compositor that no one can see.
  static let channelTolerance = 3

  /// Why `new` does not match `old`, or nil when it does.
  static func mismatch(_ old: CGImage, _ new: CGImage) -> String? {
    guard old.width == new.width, old.height == new.height else {
      return
        "The snapshot is \(new.width)×\(new.height) px, the baseline \(old.width)×\(old.height) px."
    }
    let changed = changedPixels(old, new)
    guard changed.count > maxChangedPixels else { return nil }
    let box = changed.bounds
    return """
      \(changed.count) pixels changed (at most \(maxChangedPixels) may), within \
      x \(box.minX)–\(box.maxX), y \(box.minY)–\(box.maxY) px from the top left.
      """
  }

  /// The pixels that differ by more than `channelTolerance` in any channel, and the box that
  /// holds them.
  static func changedPixels(_ old: CGImage, _ new: CGImage) -> (count: Int, bounds: CGRect) {
    let a = rgba(old)
    let b = rgba(new)
    let width = old.width
    var count = 0
    var minX = Int.max
    var minY = Int.max
    var maxX = -1
    var maxY = -1
    var index = 0
    let pixels = width * old.height
    while index < pixels {
      let o = index * 4
      if abs(Int(a[o]) - Int(b[o])) > channelTolerance
        || abs(Int(a[o + 1]) - Int(b[o + 1])) > channelTolerance
        || abs(Int(a[o + 2]) - Int(b[o + 2])) > channelTolerance
        || abs(Int(a[o + 3]) - Int(b[o + 3])) > channelTolerance
      {
        count += 1
        let x = index % width
        let y = index / width
        minX = min(minX, x)
        maxX = max(maxX, x)
        minY = min(minY, y)
        maxY = max(maxY, y)
      }
      index += 1
    }
    let bounds =
      count == 0 ? .zero : CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    return (count, bounds)
  }

  /// The image as 8-bit sRGB RGBA bytes, top row first.
  static func rgba(_ image: CGImage) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    bytes.withUnsafeMutableBytes { buffer in
      let context = CGContext(
        data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
        bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return bytes
  }

  /// The baseline in grey with the changed pixels in red, for the failure report.
  static func difference(_ old: CGImage, _ new: CGImage) -> CGImage {
    var a = rgba(old)
    let b = rgba(new)
    var index = 0
    while index < a.count {
      let changed = (0..<4).contains {
        abs(Int(a[index + $0]) - Int(b[index + $0])) > channelTolerance
      }
      if changed {
        a[index] = 255
        a[index + 1] = 0
        a[index + 2] = 0
      } else {
        let grey = UInt8((Int(a[index]) + Int(a[index + 1]) + Int(a[index + 2])) / 6 + 128)
        a[index] = grey
        a[index + 1] = grey
        a[index + 2] = grey
      }
      a[index + 3] = 255
      index += 4
    }
    return image(rgba: a, width: old.width, height: old.height)
  }

  /// An image from 8-bit sRGB RGBA bytes, top row first.
  static func image(rgba: [UInt8], width: Int, height: Int) -> CGImage {
    CGImage(
      width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
      bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
      provider: CGDataProvider(data: Data(rgba) as CFData)!, decode: nil,
      shouldInterpolate: false, intent: .defaultIntent)!
  }

  static func png(_ image: CGImage) -> Data {
    NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
  }
}

extension NSImage {
  var cgImage: CGImage { cgImage(forProposedRect: nil, context: nil, hints: nil)! }
}

extension Diffing where Value == NSImage {
  /// Compares images with `ScreenComparison`, and attaches the baseline, the new image and their
  /// difference when they don't match.
  static var screen: Diffing {
    .diff(
      toData: { ScreenComparison.png($0.cgImage) },
      fromData: { NSImage(data: $0)! },
      diffV2: { old, new in
        guard let message = ScreenComparison.mismatch(old.cgImage, new.cgImage) else { return nil }
        var attachments: [DiffAttachment] = [
          .data(ScreenComparison.png(old.cgImage), name: "reference.png"),
          .data(ScreenComparison.png(new.cgImage), name: "failure.png"),
        ]
        if old.cgImage.width == new.cgImage.width, old.cgImage.height == new.cgImage.height {
          attachments.append(
            .data(
              ScreenComparison.png(ScreenComparison.difference(old.cgImage, new.cgImage)),
              name: "difference.png"))
        }
        return (message, attachments)
      })
  }
}

extension Snapshotting where Value == NSImage, Format == NSImage {
  /// A screenshot compared with `ScreenComparison`.
  static var screen: Snapshotting {
    Snapshotting(pathExtension: "png", diffing: .screen)
  }
}
