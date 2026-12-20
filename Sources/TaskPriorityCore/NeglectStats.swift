import Foundation

private struct Neglect {
  var starts = 0.0
  var stops = 0.0
  var swaps = 0.0
  var minutes = 0.0
  var recoveries: [Double] = []
}

extension StatsEngine {
  /// Charge only the overlap to each period. Credit the full recovery time once,
  /// in the period where the project stopped starving.
  static func neglectStats(
    _ input: StatsInput, range: ClosedRange<LocalDay>,
    add: (String, Double?, StatGroupKind, UUID?) -> Void
  ) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = input.timeZone
    let start = range.lowerBound.start(in: calendar)
    let end = min(input.through, range.upperBound.adding(days: 1).start(in: calendar))
    var projects: [UUID: Neglect] = [:]
    var open: [UUID: Date] = [:]
    for event in input.neglectEvents {
      if event.day > range.upperBound { break }
      guard let id = event.projectID else { continue }
      let included = range.contains(event.day)
      switch event.kind {
      case .projectStarving:
        open[id] = event.at
        if included { projects[id, default: Neglect()].starts += 1 }
      case .projectRecovered:
        let began = open.removeValue(forKey: id)
        guard included else { continue }
        projects[id, default: Neglect()].stops += 1
        if let began {
          projects[id]!.minutes +=
            max(0, min(end, event.at).timeIntervalSince(max(start, began))) / 60
          projects[id]!.recoveries.append(event.at.timeIntervalSince(began) / 60)
        }
      case .swapped:
        if included { projects[id, default: Neglect()].swaps += 1 }
      default: break
      }
    }
    for (id, began) in open {
      projects[id, default: Neglect()].minutes +=
        max(0, end.timeIntervalSince(max(start, began))) / 60
    }
    func mean(_ times: [Double]) -> Double? {
      times.isEmpty ? nil : times.reduce(0, +) / Double(times.count)
    }
    add("projects.neglectedMinutes", projects.values.reduce(0) { $0 + $1.minutes }, .all, nil)
    add("projects.recoveryMinutes.mean", mean(projects.values.flatMap(\.recoveries)), .all, nil)
    for (id, project) in projects.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
      add("projects.starved", project.starts, .project, id)
      add("projects.recovered", project.stops, .project, id)
      add("projects.swapped", project.swaps, .project, id)
      add("projects.neglectedMinutes", project.minutes, .project, id)
      add("projects.recoveryMinutes.mean", mean(project.recoveries), .project, id)
    }
  }
}
