import Foundation
import TaskPriorityCore
import TaskPriorityIPC
import TaskPriorityStore
import Testing

@Test func goalStripsPreserveOrderButStatsExportOnlyDailyCounts() throws {
  var calendar = Calendar(identifier: .gregorian)
  calendar.firstWeekday = 2
  let date = { (day: Int, hour: Int) in
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
  }
  let now = date(16, 12)
  let store = try Store.inMemory()
  let area = Area(name: "Home", kind: .personal, weeklyHours: 10)
  try store.save(AreaRecord(area, at: now), at: now)
  let goal = Goal(name: "Private aim", areaID: area.id, horizon: .thisYear)
  let other = Goal(name: goal.name, areaID: area.id, horizon: .thisYear)
  for item in [goal, other] { try store.save(GoalRecord(item, at: now), at: now) }
  for (day, hour, rating) in [
    (16, 10, GoalCheckIn.Rating.onTrack), (14, 11, .slow), (14, 9, .slow),
    (14, 10, .stuck), (13, 23, .stuck), (17, 1, .slow),
  ] {
    try store.record(
      GoalCheckIn(goalID: goal.id, rating: rating, note: "Secret", at: date(day, hour)))
  }
  try store.record(GoalCheckIn(goalID: other.id, rating: .slow, at: now))
  let handler = IPCHandler(
    service: TaskService(store: store, reminders: FakeReminders()),
    engineContext: { _ in throw IPCError.badMessage("unused") }, calendar: calendar, clock: { now })
  let config = handler.statsConfig()
  let report = try store.statsReport(.week, config: config, now: now)
  #expect(report.goalCheckIns.count == 2)
  // Check-ins have their own strips; without task metrics no goal gets a task group.
  #expect(report.groups.isEmpty)
  let strip = try #require(report.goalCheckIns.first { $0.id == goal.id })
  #expect(strip.marks.map(\.rating) == [.slow, .stuck, .slow, .onTrack])
  let last = try store.statsReport(.week, offset: -1, config: config, now: now)
  #expect(last.goalCheckIns.flatMap(\.marks).map(\.rating) == [.stuck])

  guard case .stats(let stats) = handler.handle(.stats(StatsRequest(period: .week))) else {
    Issue.record("stats failed")
    return
  }
  let days = stats.goalCheckIns.filter { $0.goalID == goal.id }
  #expect(days.map(\.day) == ["2026-12-14", "2026-12-16"])
  #expect(days.first?.counts == ["goals.checkIns.slow": 2, "goals.checkIns.stuck": 1])
  #expect(days.last?.counts == ["goals.checkIns.onTrack": 1])
  let json = String(decoding: try JSONEncoder().encode(stats), as: UTF8.self)
  #expect(!json.contains(goal.name) && !json.contains("Secret"))
  let csv = try store.statsCSV(config: config, now: now)
  let rows = csv.components(separatedBy: "\r\n").filter {
    $0.hasPrefix("day,2026-12-14,2026-12-14,goals.checkIns.slow,goal,\(goal.id),")
  }
  #expect(rows.count == 1)
  #expect(rows.first?.hasSuffix("Private aim,2,count,false,2026-12-13") == true)
  #expect(!csv.contains("Secret"))
}
