import Foundation

public enum ActionSource: String, Codable, CaseIterable, Sendable {
  case now, today, inbox, mcp, board, review, reminders
}

public enum PickOutcome: String, CaseIterable, Sendable {
  case finished, snoozed, dropped, swappedAway, sentBack
}

extension StatMetric {
  static let pickMetrics: [StatMetric] = {
    var metrics: [StatMetric] = []
    for prefix in ["picks", "picks.planOrder", "picks.cueDue", "picks.starving"] {
      metrics.append(StatMetric("\(prefix).shown", .count, .newEvents))
      for outcome in PickOutcome.allCases {
        metrics.append(
          StatMetric(
            "\(prefix).\(outcome.rawValue)", .count,
            outcome == .swappedAway ? .pickActions : .newEvents))
      }
    }
    for source in ActionSource.allCases {
      for outcome in PickOutcome.allCases {
        metrics.append(
          StatMetric("picks.source.\(source.rawValue).\(outcome.rawValue)", .count, .pickActions))
      }
    }
    return metrics
  }()
}

extension StatsEngine {
  /// A pick can be snoozed and still finished. Credit each action once per task-day,
  /// to the source of its first occurrence after the pick was shown.
  static func pickStats(
    _ events: ArraySlice<StatEvent>, add: (String, Double?, StatGroupKind, UUID?) -> Void
  ) {
    var shown: [StatsInput.TaskDay: String] = [:]
    var credited: [StatsInput.TaskDay: Set<PickOutcome>] = [:]
    var counts: [String: Double] = [:]
    for event in events {
      guard let task = event.kind == .swapped ? event.displacedTaskID : event.taskID else {
        continue
      }
      let key = StatsInput.TaskDay(task: task, day: event.day)
      let outcome: PickOutcome
      switch event.kind {
      case .pickShown:
        guard shown[key] == nil else { continue }
        let reason = event.tag ?? "unknown"
        shown[key] = reason
        counts["picks.shown", default: 0] += 1
        counts["picks.\(reason).shown", default: 0] += 1
        continue
      case .done: outcome = .finished
      case .snoozed: outcome = .snoozed
      case .dropped: outcome = .dropped
      case .sentBack: outcome = .sentBack
      case .swapped: outcome = .swappedAway
      default: continue
      }
      guard let reason = shown[key], credited[key, default: []].insert(outcome).inserted else {
        continue
      }
      counts["picks.\(outcome.rawValue)", default: 0] += 1
      counts["picks.\(reason).\(outcome.rawValue)", default: 0] += 1
      if let source = event.actionSource {
        counts["picks.source.\(source.rawValue).\(outcome.rawValue)", default: 0] += 1
      }
    }
    for metric in StatMetric.pickMetrics {
      add(metric.id, counts[metric.id, default: 0], .all, nil)
    }
  }
}
