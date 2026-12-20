import Foundation
import GRDB
import TaskPriorityCore

extension Store {
  public func recordCalendarDay(_ day: LocalDay, load: CalendarLoad, at now: Date) throws {
    try writer.write { db in
      // On upgrade, preserve the original totals even if Calendar has changed since then.
      try db.execute(
        sql: """
          INSERT OR IGNORE INTO statSample (day, metric, value, takenAt)
          VALUES (?, ?, ?, ?), (?, ?, ?, ?)
          """,
        arguments: [
          day.iso, StatMetric.commitmentsSample, load.commitments.count, now,
          day.iso, StatMetric.commitmentMinutesSample, load.minutes, now,
        ])
      try Self.sample(
        db, day: day, metric: StatMetric.travelSample, Double(load.travelMinutes), at: now)
      try db.execute(
        sql: "DELETE FROM statSample WHERE day = ? AND metric = 'calendar.timeOffToday'",
        arguments: [day.iso])
      try db.execute(sql: "DELETE FROM statOccurrence WHERE day = ?", arguments: [day.iso])
      for key in load.commitments.union(load.timeOff) {
        try db.execute(
          sql:
            "INSERT INTO statOccurrence (day, seriesID, occurrenceDate, timeOff) VALUES (?, ?, ?, ?)",
          arguments: [day.iso, key.seriesID, key.occurrenceDate, load.timeOff.contains(key)])
      }
      try db.execute(sql: "INSERT INTO statDirty (day) VALUES (?)", arguments: [day.iso])
    }
  }

  static func calendarOutcomes(
    _ db: Database, range: ClosedRange<LocalDay>,
    samples: inout [StatSample], daysOff: inout [LocalDay: Double]
  ) throws {
    for sample in samples where sample.metric == "calendar.timeOffToday" && sample.value == 1 {
      daysOff[sample.day] = 1
    }
    // Start from sampled days so an empty calendar has zero unmarked commitments, not no data.
    for row in try Row.fetchAll(
      db,
      sql: """
        SELECT s.day, SUM(CASE WHEN o.timeOff = 0 AND m.mark IS NULL THEN 1 ELSE 0 END) AS unmarked,
          MAX(CASE WHEN o.timeOff = 1 AND (m.mark IS NULL OR m.mark != 'skipped') THEN 1 ELSE 0 END) AS off
        FROM statSample s LEFT JOIN statOccurrence o ON o.day = s.day
        LEFT JOIN occurrenceMark m ON m.seriesID = o.seriesID AND m.occurrenceDate = o.occurrenceDate
        WHERE s.metric = ? AND s.day BETWEEN ? AND ? GROUP BY s.day
        """, arguments: [StatMetric.travelSample, range.lowerBound.iso, range.upperBound.iso])
    {
      guard let day = LocalDay(iso: row["day"]) else { continue }
      if row["off"] as Bool { daysOff[day] = 1 }
      samples.append(StatSample(day: day, metric: "calendar.unmarked", value: row["unmarked"]))
    }
  }
}
