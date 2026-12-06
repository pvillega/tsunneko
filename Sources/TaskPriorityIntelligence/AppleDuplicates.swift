#if canImport(FoundationModels) && canImport(NaturalLanguage)
  import Foundation
  import FoundationModels
  import NaturalLanguage

  /// Apple's on-device model flags likely duplicates at capture (R4-Q3): sentence embeddings
  /// pick candidates, then the model confirms each pair. Free and private, but it missed half the
  /// duplicate groups in the December comparison, so a Codex batch runs during inbox processing too.
  @available(macOS 26, iOS 26, *)
  public struct AppleDuplicateFinder: DuplicateFinder {
    public var name: String { "Apple on-device" }
    /// Pairs farther apart than this are never asked about (the harness used 1.0).
    public var maxDistance = 1.0

    public init() {}

    public static var isAvailable: Bool {
      if case .available = SystemLanguageModel.default.availability { return true }
      return false
    }

    @Generable struct Verdict {
      @Guide(description: "true only if both items describe the same real-world action")
      var duplicate: Bool
    }

    /// Ids in `existing` that duplicate `new`, nearest first.
    public func duplicates(of new: TaskText, among existing: [TaskText]) async throws -> [String] {
      guard Self.isAvailable else {
        throw IntelligenceError.unavailable("Apple Intelligence is not available on this Mac.")
      }
      guard let embedding = NLEmbedding.sentenceEmbedding(for: .english) else { return [] }
      let candidates = existing.compactMap { item -> (TaskText, Double)? in
        let distance = embedding.distance(between: new.title, and: item.title)
        return distance < maxDistance ? (item, distance) : nil
      }.sorted { $0.1 < $1.1 }
      var found: [String] = []
      for (item, _) in candidates {
        let session = LanguageModelSession(
          instructions:
            "Decide whether two inbox items are duplicates of the same task. Different people, clients or documents mean not duplicates."
        )
        let verdict = try await session.respond(
          to: "A: \(new.title)\nB: \(item.title)", generating: Verdict.self
        ).content
        if verdict.duplicate { found.append(item.id) }
      }
      return found
    }

    public func duplicateGroups(_ tasks: [TaskText]) async throws -> [[String]] {
      var groups: [[String]] = []
      var grouped = Set<String>()
      for (index, task) in tasks.enumerated() where !grouped.contains(task.id) {
        let rest = tasks[(index + 1)...].filter { !grouped.contains($0.id) }
        let matches = try await duplicates(of: task, among: Array(rest))
        if !matches.isEmpty {
          groups.append([task.id] + matches)
          grouped.formUnion([task.id] + matches)
        }
      }
      return groups
    }
  }
#endif
