import Foundation
import TaskPriorityCore
import TaskPriorityStore
import Testing

@testable import TaskPriorityIPC

extension IPCTests {
  @Test func statsExposePickReasonSourceAndNeglectOverTheSocket() throws {
    defer { cleanUp() }
    try store.writer.write {
      try $0.execute(
        sql: "UPDATE statMeta SET value = ? WHERE key IN ('newEventsSince', 'pickActionsSince')",
        arguments: [now.addingTimeInterval(-86400)])
    }
    let item = TaskItem(title: "Private", areaID: work.id, projectID: alpha.id, createdAt: now)
    try store.save(TaskRecord(item, at: now), at: now)
    let other = Project(name: "Other", areaID: work.id, share: 0.5)
    try store.save(ProjectRecord(other, at: now), at: now)
    try store.record(HistoryRecord(taskId: nil, projectId: other.id, kind: .dropped, at: now))
    try store.record(
      HistoryRecord(
        taskId: item.id, projectId: alpha.id, kind: .pickShown, at: now, detail: "planOrder"))
    try store.record(
      HistoryRecord(
        taskId: nil, projectId: alpha.id, kind: .projectStarving, at: now.addingTimeInterval(-3600))
    )
    try store.record(
      HistoryRecord(taskId: nil, projectId: alpha.id, kind: .projectRecovered, at: now))
    guard case .task = try client.send(.complete(id: item.id)),
      case .stats(let stats) = try client.send(.stats(StatsRequest(period: .week)))
    else {
      Issue.record("Could not complete the pick and read stats")
      return
    }
    #expect(stats.metrics.first { $0.id == "picks.planOrder.finished" }?.value == 1)
    #expect(stats.metrics.first { $0.id == "picks.source.mcp.finished" }?.value == 1)
    #expect(stats.metrics.first { $0.id == "projects.recoveryMinutes.mean" }?.value == 60)
    let recovered = try #require(stats.groups?.first { $0.id == alpha.id })
    #expect(recovered.metrics.first { $0.id == "projects.recoveryMinutes.mean" }?.value == 60)
    let untouched = try #require(stats.groups?.first { $0.id == other.id })
    let mean = try #require(untouched.metrics.first { $0.id == "projects.recoveryMinutes.mean" })
    #expect(mean.value == nil)
    #expect(untouched.metrics.first { $0.id == "projects.neglectedMinutes" }?.value == 0)
    #expect(untouched.metrics.first { $0.id == "projects.swapped" }?.value == 0)
    #expect(!String(decoding: try JSONEncoder().encode(stats), as: UTF8.self).contains(item.title))
  }
}
