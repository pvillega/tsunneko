import Foundation
import TaskPriorityCore
import TaskPriorityStore
import Testing

extension StatsStoreTests {
  @Test func csvPreservesShippedColumnsAndMetricUnits() throws {
    let store = try seeded()
    let now = date("2026-12-09T10:00:00Z")
    try store.record(
      HistoryRecord(taskId: task, projectId: nil, kind: .done, at: date("2026-12-07T10:00:00Z")))
    let streaks = try store.streaks(
      config: config(), now: now, workDays: [2, 3, 4, 5, 6], holidays: [])
    let csv = try store.statsCSV(config: config(), now: now, streaks: streaks)
    // One week's all-group rows cover every shipped metric, including weekly streaks.
    // Extend the fixture when shipping new columns or metrics. Values can change on rebuild.
    let url = try #require(Bundle.module.url(forResource: "ShippedStats", withExtension: "csv"))
    let shipped = try CSVContract(String(decoding: Data(contentsOf: url), as: UTF8.self))
    let exported = try CSVContract(csv)
    #expect(exported.header.starts(with: shipped.header))
    for (metric, units) in shipped.units {
      #expect(exported.units[metric] == units, "Shipped metric: \(metric)")
    }
  }
}

// The fixture and seeded store contain no names that require CSV quoting.
private struct CSVContract {
  let header: [Substring]
  var units: [Substring: Set<Substring>] = [:]

  init(_ csv: String) throws {
    let lines = csv.split(whereSeparator: \.isNewline)
    header = try #require(lines.first).split(separator: ",", omittingEmptySubsequences: false)
    let metric = try #require(header.firstIndex(of: "metric"))
    let unit = try #require(header.firstIndex(of: "unit"))
    for line in lines.dropFirst() {
      let fields = line.split(separator: ",", omittingEmptySubsequences: false)
      try #require(fields.count == header.count, "\(line)")
      units[fields[metric], default: []].insert(fields[unit])
    }
    try #require(!units.isEmpty)
  }
}
