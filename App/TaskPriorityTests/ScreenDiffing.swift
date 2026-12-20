import AppKit
import SnapshotTesting

/// swift-snapshot-testing's strategy for `ScreenComparison`. The panel tests compare without the
/// package: Xcode 27.1 makes Swift Testing, which it imports, unavailable in UI test bundles.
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
