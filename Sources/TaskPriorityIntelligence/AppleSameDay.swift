#if canImport(FoundationModels)
  import Foundation
  import FoundationModels

  /// Onboarding's same-day propagation: when the owner classifies an all-day entry, Apple's
  /// on-device model judges whether another all-day entry on the same day, from another calendar,
  /// is the same occasion filed twice. Off in the app until `tp-eval … apple-same-day` passes.
  @available(macOS 26, iOS 26, *)
  public struct AppleSameDayMatcher: Sendable {
    public init() {}

    public static var isAvailable: Bool {
      if case .available = SystemLanguageModel.default.availability { return true }
      return false
    }

    @Generable struct Verdict {
      @Guide(
        description:
          "true only if both entries clearly name the same occasion, such as the same public holiday or the same person's birthday"
      )
      var sameOccasion: Bool
    }

    /// Whether `candidate` is the same occasion as `classified`, which the owner marked as `kind`
    /// (for example "birthday"). Both are all-day entries on the same day in different calendars.
    public func isSameOccasion(_ classified: String, kind: String, candidate: String) async throws
      -> Bool
    {
      guard Self.isAvailable else {
        throw IntelligenceError.unavailable("Apple Intelligence is not available on this Mac.")
      }
      let session = LanguageModelSession(
        instructions: """
          Two all-day calendar entries fall on the same day in different calendars. Decide whether \
          they are the same occasion entered twice, possibly worded differently or in another \
          language. A holiday and a birthday on the same day are different occasions. Birthdays or \
          anniversaries of different people are different occasions. When unsure, answer false.
          """)
      return try await session.respond(
        to: "A (\(kind)): \(classified)\nB: \(candidate)", generating: Verdict.self
      ).content.sameOccasion
    }
  }
#endif
