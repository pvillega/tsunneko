import Foundation
import TaskPriorityCore
import TaskPriorityIntelligence
import TaskPriorityStore
#if !APP_STORE
  import TaskPriorityCodex
#endif

/// Estimates (C17) and duplicate detection (C18): Apple's on-device model flags duplicates at
/// capture; Codex suggests estimates on clarify and runs the duplicate batch in the inbox.
extension AppModel {
  // The Mac App Store build leaves Codex out: it would send task titles to a third party
  // and run another app (guidelines 5.1.2 and 2.5.2). Only Apple's on-device model runs there.
  #if !APP_STORE
    /// The Codex executable, if installed. While `TP_NOW` freezes the clock, as in tests and
    /// screenshots, Codex and Apple's on-device model count as missing, so what this Mac has
    /// installed doesn't change what the screens show.
    nonisolated static var codexExecutable: URL? {
      AppClock.fixed == nil ? CodexProvider.locate() : nil
    }

    var codex: CodexProvider? {
      Self.codexExecutable.map { CodexProvider(model: settings.estimateModel, executable: $0) }
    }

    var codexStatus: String {
      codex == nil
        ? "Codex is not installed. Install it and run `codex login` to get estimates and the duplicate batch."
        : "Using \(settings.estimateModel.rawValue) through Codex."
    }

    /// A Codex estimate for one task title, or an explanation of why there is none.
    nonisolated func suggestEstimate(for title: String, model: CodexProvider.Model) async -> Result<
      EstimateRange, Error
    > {
      guard let url = Self.codexExecutable else {
        return .failure(IntelligenceError.unavailable("Codex is not installed."))
      }
      do {
        let result = try await CodexProvider(model: model, executable: url)
          .estimate([TaskText(id: "t1", title: title)])
        guard let range = result["t1"] else {
          return .failure(IntelligenceError.badResponse("no estimate returned"))
        }
        return .success(range)
      } catch {
        return .failure(error)
      }
    }
  #endif

  /// Flags each new item that the on-device model thinks duplicates an open item (R4-Q3).
  func checkDuplicates(_ created: [TaskRecord]) {
    guard #available(macOS 26, *), AppClock.fixed == nil, AppleDuplicateFinder.isAvailable,
      !created.isEmpty
    else {
      return
    }
    let open = (try? store.tasks(statuses: [.inbox, .next, .waiting])) ?? []
    let service = service
    Task {
      for record in created {
        let others = open.filter { $0.id != record.id && !created.contains($0) }
          .map { TaskText(id: $0.id.uuidString, title: $0.title) }
        guard
          let match = try? await AppleDuplicateFinder().duplicates(
            of: TaskText(id: record.id.uuidString, title: record.title), among: others
          ).first,
          let other = UUID(uuidString: match)
        else { continue }
        try? service.flagDuplicate(record.id, of: other, now: AppClock.now)
        self.changed()
      }
    }
  }

  #if !APP_STORE
    /// One Codex batch over the inbox and next actions (inbox processing and Weekly Review).
    func findDuplicates() {
      guard let codex else {
        lastError = codexStatus
        return
      }
      let items = ((try? store.tasks(statuses: [.inbox, .next, .waiting])) ?? [])
        .filter { $0.orphanedAt == nil }
      duplicateSearch = .running
      Task {
        do {
          let groups = try await codex.duplicateGroups(
            items.map { TaskText(id: $0.id.uuidString, title: $0.title) })
          duplicateSearch = .found(groups.map { $0.compactMap(UUID.init(uuidString:)) })
        } catch {
          duplicateSearch = .idle
          lastError = "\(error)"
        }
      }
    }
  #endif

  /// Merges after the owner confirms (Q15); the oldest task in a group is kept.
  func merge(_ ids: [UUID]) {
    let records = ids.compactMap { record($0) }.sorted { $0.createdAt < $1.createdAt }
    guard let keep = records.first else { return }
    perform {
      for duplicate in records.dropFirst() {
        try service.merge(duplicate.id, into: keep.id, now: AppClock.now)
      }
    }
    if case .found(let groups) = duplicateSearch {
      // Drop the merged tasks from every group, and groups with nothing left to merge.
      let merged = Set(records.dropFirst().map(\.id))
      duplicateSearch = .found(
        groups.map { $0.filter { !merged.contains($0) } }.filter { $0.count > 1 })
    }
  }

  func notDuplicate(_ id: UUID) {
    perform { try service.flagDuplicate(id, of: nil, now: AppClock.now) }
  }
}

enum DuplicateSearch: Equatable {
  case idle
  case running
  case found([[UUID]])
}
