import Foundation
import GRDB
import TaskPriorityCore
import Testing

@testable import TaskPriorityStore

/// The evidence the store records for achievements, the permanent ledger and the observer.
@Suite(.serialized) struct AchievementStoreTests {
  static let utc = TimeZone(identifier: "UTC")!
  let calendar = StatsCalendar(firstWeekday: 2, yearStart: .newYear)
  let gregorian: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    return calendar
  }()
  let work = Area(name: "Work", kind: .work, weeklyHours: 40)

  static func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

  func path() -> String {
    FileManager.default.temporaryDirectory
      .appendingPathComponent("tp-achievements-\(UUID().uuidString).sqlite").path
  }

  /// A task row for `id`, so history rows that name it pass the foreign key check.
  @discardableResult
  func task(_ store: Store, _ id: UUID = UUID(), at: Date) throws -> UUID {
    var record = TaskRecord(inbox: "Task", at: at)
    record.id = id
    try store.save(record, at: at)
    return id
  }

  func history(_ store: Store, _ kind: HistoryRecord.Kind) throws -> [HistoryRecord] {
    try store.writer.read {
      try HistoryRecord.filter(Column("kind") == kind.rawValue).order(Column("at")).fetchAll($0)
    }
  }

  // MARK: Evidence

  @Test func aStatusSaveAndItsHistoryRowCommitTogether() throws {
    let store = try Store.inMemory()
    let now = Self.date("2026-11-02T09:00:00Z")
    try store.save(AreaRecord(work, at: now), at: now)
    var task = TaskRecord(inbox: "Write", at: now)
    try store.save(task, at: now)
    task.status = .done
    // A row that can't be written (its project doesn't exist) takes the status change with it.
    let broken = HistoryRecord(taskId: task.id, projectId: UUID(), kind: .done, at: now)
    #expect(throws: (any Error).self) {
      try store.save(task, at: now, logging: [broken])
    }
    #expect(try store.task(id: task.id)?.status == .inbox)
  }

  @Test func clarifyingTheLastInboxItemRecordsTheClearanceOnce() throws {
    let store = try Store.inMemory()
    let service = TaskService(store: store, reminders: FakeReminders())
    let now = Self.date("2026-11-02T09:00:00Z")
    try store.save(AreaRecord(work, at: now), at: now)
    let items = try service.capture("One\nTwo\nThree", calendar: gregorian, now: now)
    // An orphaned item waits for review and isn't in the inbox.
    var orphan = items[2]
    orphan.orphanedAt = now
    try store.save(orphan, at: now)
    func clarify(_ index: Int, minutes: Double) throws {
      try service.clarify(
        items[index].id, Clarification(title: items[index].title, outcome: .next, areaID: work.id),
        now: now.addingTimeInterval(minutes * 60))
    }
    try clarify(0, minutes: 1)
    #expect(try history(store, .inboxCleared).isEmpty)
    try clarify(1, minutes: 2)
    let cleared = try history(store, .inboxCleared)
    #expect(cleared.map(\.taskId) == [items[1].id])
    #expect(cleared.map(\.at) == [now.addingTimeInterval(120)])
    // Clarifying a task already out of the inbox again doesn't clear it again.
    try clarify(1, minutes: 3)
    #expect(try history(store, .inboxCleared).count == 1)
  }

  @Test func goalSavesWithoutAStatusChangeLogNoTransition() throws {
    let store = try Store.inMemory()
    let created = Self.date("2026-11-02T09:00:00Z")
    try store.save(AreaRecord(work, at: created), at: created)
    var goal = GoalRecord(Goal(name: "Run", areaID: work.id, horizon: .thisYear), at: created)
    try store.save(goal, at: created)
    goal.name = "Run a 10k"
    try store.save(goal, at: created.addingTimeInterval(60))
    #expect(try history(store, .goalStatus).isEmpty)
  }

  @Test func aClarifiedRowWithTheInboxAlreadyEmptyClearsNothing() throws {
    let store = try Store.inMemory()
    let now = Self.date("2026-11-02T09:00:00Z")
    var task = TaskRecord(inbox: "Filed", at: now)
    task.status = .next
    try store.save(
      task, at: now,
      logging: [HistoryRecord(taskId: task.id, projectId: nil, kind: .clarified, at: now)])
    #expect(try history(store, .inboxCleared).isEmpty)
  }

  @Test func projectAndGoalSavesRecordTheirTransitionsAndGoalCreation() throws {
    let store = try Store.inMemory()
    let created = Self.date("2026-11-02T09:00:00Z")
    try store.save(AreaRecord(work, at: created), at: created)
    var project = ProjectRecord(Project(name: "Alpha", areaID: work.id, share: 0.5), at: created)
    try store.save(project, at: created)
    project.name = "Alpha 2"
    try store.save(project, at: created.addingTimeInterval(60))
    project.status = .done
    try store.save(project, at: created.addingTimeInterval(120))
    let projects = try history(store, .projectStatus)
    #expect(projects.map(\.detail) == ["active → done"])
    #expect(projects.map(\.projectId) == [project.id])
    #expect(projects.map(\.at) == [created.addingTimeInterval(120)])

    var goal = GoalRecord(Goal(name: "Run", areaID: work.id, horizon: .thisYear), at: created)
    try store.save(goal, at: created)
    goal.status = .achieved
    goal.closedAt = created.addingTimeInterval(299)
    try store.save(goal, at: created.addingTimeInterval(300))
    goal.status = .active
    goal.closedAt = nil
    try store.save(goal, at: created.addingTimeInterval(400))
    let goals = try history(store, .goalStatus)
    #expect(goals.map(\.detail) == ["active → achieved", "achieved → active"])
    #expect(goals.map(\.at) == [created.addingTimeInterval(299), created.addingTimeInterval(400)])
    #expect(goals.allSatisfy { $0.goalId == goal.id && $0.areaId == work.id })
    let creations = try history(store, .goalCreated)
    #expect(creations.map(\.goalId) == [goal.id] && creations.map(\.at) == [created])
    #expect(creations.first?.utcOffset != nil)

    // The reopen keeps the first achievement's date, which closedAt alone would lose.
    let awards = try store.evaluateAchievements(
      calendar: calendar, now: created.addingTimeInterval(500))
    #expect(awards.first { $0.badgeID == "achieved" }?.earnedAt == created.addingTimeInterval(299))
    #expect(awards.first { $0.badgeID == "north-star" }?.earnedAt == created)
  }

  @Test func remindersCompletionsRecordUnknownTimesAndOccurrences() throws {
    let store = try Store.inMemory()
    let now = Self.date("2026-11-05T12:00:00Z")
    let completed = Self.date("2026-11-04T08:00:00Z")
    try store.save(AreaRecord(work, at: now), at: now)
    var known = TaskRecord(inbox: "Known", reminderID: "R1", at: now)
    known.status = .next
    known.areaId = work.id
    var unknown = TaskRecord(inbox: "Unknown", reminderID: "R2", at: now)
    unknown.status = .next
    unknown.areaId = work.id
    for task in [known, unknown] { try store.save(task, at: now) }
    let result = try store.reconcile(
      reminders: [
        ReminderEntry(
          id: "R1", listID: "L", title: "Known", isCompleted: true, completionDate: completed),
        ReminderEntry(id: "R2", listID: "L", title: "Unknown", isCompleted: true),
      ], roles: [:], projectAreas: [:], now: now)
    try store.apply(result, at: now)
    let done = Dictionary(uniqueKeysWithValues: try history(store, .done).map { ($0.taskId!, $0) })
    #expect(done[known.id]?.at == completed && done[known.id]?.timeUnknown == false)
    #expect(done[unknown.id]?.at == now && done[unknown.id]?.timeUnknown == true)
    #expect(done[known.id]?.occurrence == "")
    let statuses = try store.achievementStatuses(calendar: calendar)
    #expect(statuses.first { $0.badge.id == "getting-things-done" }?.count == 1)
  }

  /// The cause is the first work at or after the starvation, and only the work from it on is
  /// undone: its minutes this week, its completions, and nothing closed before it.
  @Test func recoveryCauseUndoesExactlyTheWorkFromTheCauseOn() throws {
    let home = Area(name: "Home", kind: .personal, weeklyHours: 10)
    let week = gregorian.dateInterval(of: .weekOfYear, for: Self.date("2026-11-04T12:00:00Z"))!
    func at(_ days: Double, _ hours: Double = 0) -> Date {
      week.start.addingTimeInterval(days * 86400 + hours * 3600)
    }
    final class Setup {
      let store: Store
      let project: Project
      var tasks: [TaskRecord] = []
      init(_ store: Store, _ project: Project) {
        self.store = store
        self.project = project
      }
      @discardableResult func log(
        _ kind: HistoryRecord.Kind, _ at: Date, task: Int? = nil, minutes: Int = 0
      ) throws -> UUID {
        let row = HistoryRecord(
          taskId: task.map { tasks[$0].id }, projectId: project.id, kind: kind, at: at,
          minutes: minutes)
        try store.record(row)
        return row.id
      }
    }
    // A share of 0 starves only by days unseen; a share of 1 also by minutes this week.
    func setup(share: Double, _ statuses: [TaskItem.Status]) throws -> Setup {
      let store = try Store.inMemory()
      try store.save(AreaRecord(home, at: at(-30)), at: at(-30))
      let project = Project(name: "P", areaID: home.id, share: share)
      try store.save(ProjectRecord(project, at: at(-30)), at: at(-30))
      let setup = Setup(store, project)
      for (index, status) in statuses.enumerated() {
        var task = TaskRecord(inbox: "T\(index)", at: at(-30))
        task.status = status
        task.areaId = home.id
        task.projectId = project.id
        try store.save(task, at: at(-30))
        setup.tasks.append(task)
      }
      return setup
    }
    func cause(_ setup: Setup, now: Date) throws -> UUID? {
      let context = try setup.store.engineContext(
        now: now, calendar: gregorian, workHours: [], events: [])
      return try setup.store.writer.read {
        try Store.recoveryCause($0, project: setup.project.id, context: context)
      }
    }

    // Completing the last next action at the very moment starvation was logged is the cause.
    let instant = try setup(share: 0, [.done])
    try instant.log(.worked, at(-10), minutes: 30)
    try instant.log(.projectStarving, at(1))
    let done = try instant.log(.done, at(1), task: 0)
    #expect(try cause(instant, now: at(4, 17)) == done)

    // A task closed before the cause stays closed, so with nothing left to do there's no cause.
    let earlier = try setup(share: 0, [.done, .dropped])
    try earlier.log(.worked, at(-10), minutes: 30)
    try earlier.log(.done, at(-9), task: 0)
    try earlier.log(.projectStarving, at(1))
    try earlier.log(.worked, at(1, 1), task: 1, minutes: 20)
    #expect(try cause(earlier, now: at(4, 17)) == nil)

    // A task completed after the cause but dropped since isn't put back either.
    let redropped = try setup(share: 0, [.dropped])
    try redropped.log(.worked, at(-10), minutes: 30)
    try redropped.log(.projectStarving, at(1))
    try redropped.log(.done, at(1, 1), task: 0)
    #expect(try cause(redropped, now: at(4, 17)) == nil)

    // Work at the very start of the week counts in this week's minutes it undoes.
    let weekStart = try setup(share: 1, [.next])
    try weekStart.log(.projectStarving, at(0, -1))
    let first = try weekStart.log(.worked, at(0), task: 0, minutes: 400)
    #expect(try cause(weekStart, now: at(4, 17)) == first)

    // Undoing 100 of 400 minutes leaves 300, above half the share by Wednesday evening, so the
    // project wasn't starving without it.
    let enough = try setup(share: 1, [.next])
    try enough.log(.worked, at(0, 8), task: 0, minutes: 300)
    try enough.log(.projectStarving, at(1, 9))
    try enough.log(.worked, at(1, 10), task: 0, minutes: 100)
    #expect(try cause(enough, now: at(2, 17)) == nil)
  }

  @Test func onlyWorkThatEndsStarvationIsItsRecoveryCause() throws {
    let store = try Store.inMemory()
    let service = TaskService(store: store, reminders: FakeReminders())
    let start = Self.date("2026-11-02T09:00:00Z")
    let personal = Area(name: "Home", kind: .personal, weeklyHours: 0)
    try store.save(AreaRecord(personal, at: start), at: start)
    func project(_ name: String) throws -> (Project, [TaskRecord]) {
      let project = Project(name: name, areaID: personal.id, share: 0.5)
      try store.save(ProjectRecord(project, at: start), at: start)
      var tasks: [TaskRecord] = []
      for title in ["\(name) 1", "\(name) 2", "\(name) 3"] {
        var task = TaskRecord(inbox: title, at: start)
        task.status = .next
        task.areaId = personal.id
        task.projectId = project.id
        try store.save(task, at: start)
        tasks.append(task)
      }
      return (project, tasks)
    }
    let (worked, workedTasks) = try project("Worked")
    let (shelved, shelvedTasks) = try project("Shelved")
    try service.complete(workedTasks[0].id, now: start)
    try service.complete(shelvedTasks[0].id, now: start)
    let config = StatsConfig(calendar: calendar, timeZone: Self.utc)
    func tick(_ at: Date) throws {
      try store.recordStatsTick(
        context: try store.engineContext(now: at, calendar: gregorian, workHours: [], events: []),
        rituals: [], inboxCount: 0, config: config)
    }
    let starving = start.addingTimeInterval(5 * 86400)
    try tick(starving)
    #expect(try history(store, .projectStarving).count == 2)
    // Work on one project; shelve the other, which also ends its starvation.
    let finished = starving.addingTimeInterval(3600)
    try service.complete(workedTasks[1].id, now: finished)
    var record = try #require(try store.projects().first { $0.id == shelved.id })
    record.status = .someday
    try store.save(record, at: finished)
    try tick(finished.addingTimeInterval(3600))
    let recovered = Dictionary(
      uniqueKeysWithValues: try history(store, .projectRecovered).map { ($0.projectId!, $0) })
    let cause = try history(store, .done).first { $0.taskId == workedTasks[1].id }
    #expect(recovered[worked.id]?.causeId == cause?.id)
    #expect(recovered[shelved.id] != nil && recovered[shelved.id]?.causeId == nil)
    // Earned when the work happened, not at the later sync that noticed.
    let awards = try store.evaluateAchievements(
      calendar: calendar, now: finished.addingTimeInterval(7200))
    #expect(awards.filter { $0.badgeID == "back-in-orbit" }.map(\.earnedAt) == [finished])
    #expect(awards.first { $0.badgeID == "ship-it" } == nil)
  }

  @Test func legacyStringsMatchSavedExamples() throws {
    let store = try Store.inMemory()
    let (a, b, c, kept, revived) = (UUID(), UUID(), UUID(), UUID(), UUID())
    let at = Self.date("2026-11-02T09:00:00Z")
    let (other, waited) = (UUID(), UUID())
    for id in [a, b, c, kept, revived, other, waited] { try task(store, id, at: at) }
    try store.writer.write { db in
      // Rows as earlier builds wrote them: details, a reopen logged as a status change, and a
      // merge that logged the status drop and the merge marker at the same moment.
      let rows: [(UUID, String, String?, Double)] = [
        (revived, "statusChanged", "someday → next", 0),
        (kept, "statusChanged", "someday → next", 10),
        (a, "dropped", "next → dropped", 60), (a, "dropped", "merged into \(b.uuidString)", 60),
        (b, "dropped", "merged into \(c.uuidString)", 120),
        (other, "dropped", "merged into \(kept.uuidString)", 180),
        (revived, "done", nil, 240), (revived, "statusChanged", "done → next", 300),
        (waited, "statusChanged", "waiting → next", 360),
      ]
      for (task, kind, detail, offset) in rows {
        try db.execute(
          sql:
            "INSERT INTO history (id, taskId, kind, at, minutes, detail) VALUES (?, ?, ?, ?, 0, ?)",
          arguments: [UUID(), task, kind, at.addingTimeInterval(offset), detail])
      }
    }
    let awards = try store.evaluateAchievements(calendar: calendar, now: at.addingTimeInterval(400))
    let earned = Dictionary(
      uniqueKeysWithValues: awards.map { ("\($0.badgeID)#\($0.tier)", $0.earnedAt) })
    #expect(earned["second-wind#1"] == at)
    #expect(earned["got-it#1"] == at.addingTimeInterval(360))
    #expect(earned["seeing-double#1"] == at.addingTimeInterval(60))
    #expect(earned["russian-dolls#1"] == at.addingTimeInterval(120))
    #expect(earned["rascals-keep-pile#1"] == at.addingTimeInterval(180))
    #expect(earned["plot-twist#1"] == at.addingTimeInterval(240))
    // The legacy reopen cancelled the only completion.
    let statuses = try store.achievementStatuses(calendar: calendar)
    #expect(statuses.first { $0.badge.id == "getting-things-done" }?.count == 0)
  }

  // MARK: Ledger

  @Test func theLedgerAwardsOnceMovesDatesEarlierAndNeverRevokes() throws {
    let store = try Store.inMemory()
    let base = Self.date("2026-11-02T09:00:00Z")
    func done(_ hours: Double) throws -> UUID {
      let id = try task(store, at: base)
      try store.record(
        HistoryRecord(
          taskId: id, projectId: nil, kind: .done, at: base.addingTimeInterval(hours * 3600)))
      return id
    }
    let first = try store.evaluateAchievements(calendar: calendar, now: base)
    #expect(first.isEmpty)
    var tasks: [UUID] = []
    for hour in 1...10 { tasks.append(try done(Double(hour))) }
    let now = base.addingTimeInterval(20 * 3600)
    let awarded = try store.evaluateAchievements(calendar: calendar, now: now)
    #expect(awarded.map(\.badgeID) == ["getting-things-done"])
    #expect(awarded.first?.earnedAt == base.addingTimeInterval(10 * 3600))
    #expect(awarded.first?.discoveredAt == now && awarded.first?.backfill == false)
    #expect(try store.evaluateAchievements(calendar: calendar, now: now).isEmpty)

    // A reopen of the tenth keeps the award and its date; the count falls.
    try store.record(
      HistoryRecord(taskId: tasks[9], projectId: nil, kind: .reopened, at: now))
    #expect(try store.evaluateAchievements(calendar: calendar, now: now).isEmpty)
    #expect(try store.achievementAwards().map(\.earnedAt) == [base.addingTimeInterval(10 * 3600)])
    let status = try #require(
      try store.achievementStatuses(calendar: calendar).first {
        $0.badge.id == "getting-things-done"
      })
    #expect(status.count == 9 && status.next == 50 && status.earned.count == 1)

    // A late Reminders completion from before them moves the date earlier, without a new award.
    _ = try done(0)
    _ = try done(0.5)
    #expect(try store.evaluateAchievements(calendar: calendar, now: now).isEmpty)
    #expect(try store.achievementAwards().map(\.earnedAt) == [base.addingTimeInterval(8 * 3600)])
  }

  @Test func localTimeCountingStartsNoLaterThanTheFirstRowItCounted() throws {
    let store = try Store.inMemory()
    // A new database stamps newEventsSince with the real date; a frozen clock can log earlier.
    let stamp = Self.date("2026-12-23T08:00:00Z")
    let ritual = Self.date("2026-12-08T08:10:00Z")
    try store.writer.write {
      try $0.execute(
        sql: "UPDATE statMeta SET value = ? WHERE key = 'newEventsSince'", arguments: [stamp])
    }
    func start() throws -> Date? {
      try store.achievementStatuses(calendar: calendar).first { $0.badge.id == "first-light" }?
        .coverageStart
    }
    #expect(try start() == stamp)
    try store.logRitual(
      .dailyPlanning, trigger: ritual.addingTimeInterval(-600), outcome: .done, at: ritual)
    #expect(try start() == ritual)
    // With the stamp first, counting starts where the log does, as before.
    let later = try Store.inMemory()
    try later.writer.write {
      try $0.execute(
        sql: "UPDATE statMeta SET value = ? WHERE key = 'newEventsSince'", arguments: [ritual])
    }
    try later.logRitual(.dailyPlanning, trigger: stamp, outcome: .done, at: stamp)
    #expect(
      try later.achievementStatuses(calendar: calendar).first { $0.badge.id == "first-light" }?
        .coverageStart == stamp)
  }

  @Test func anEarnedDateNeverMovesLater() throws {
    let store = try Store.inMemory()
    let base = Self.date("2026-11-02T09:00:00Z")
    func done(_ hours: Double) throws -> UUID {
      let id = try task(store, at: base)
      try store.record(
        HistoryRecord(
          taskId: id, projectId: nil, kind: .done, at: base.addingTimeInterval(hours * 3600)))
      return id
    }
    _ = try store.evaluateAchievements(calendar: calendar, now: base)
    var tasks: [UUID] = []
    for hour in 1...10 { tasks.append(try done(Double(hour))) }
    let now = base.addingTimeInterval(20 * 3600)
    #expect(try store.evaluateAchievements(calendar: calendar, now: now).count == 1)
    // A reopen of the first, recorded late with its own earlier time, and another Done: the tenth
    // completion now falls at hour 12, yet the earned date stays at hour 10.
    try store.record(
      HistoryRecord(
        taskId: tasks[0], projectId: nil, kind: .reopened, at: base.addingTimeInterval(1.5 * 3600)))
    _ = try done(12)
    #expect(try store.evaluateAchievements(calendar: calendar, now: now).isEmpty)
    #expect(try store.achievementAwards().map(\.earnedAt) == [base.addingTimeInterval(10 * 3600)])
  }

  @Test func anAwardFoundAgainOnTheSameDateKeepsItsRecordedRule() throws {
    let store = try Store.inMemory()
    let base = Self.date("2026-11-02T09:00:00Z")
    _ = try store.evaluateAchievements(calendar: calendar, now: base)
    for hour in 1...10 {
      let id = try task(store, at: base)
      try store.record(
        HistoryRecord(
          taskId: id, projectId: nil, kind: .done, at: base.addingTimeInterval(Double(hour) * 3600))
      )
    }
    let now = base.addingTimeInterval(20 * 3600)
    #expect(try store.evaluateAchievements(calendar: calendar, now: now).count == 1)
    // As if an earlier build had awarded it under an older version of the rule.
    try store.writer.write {
      try $0.execute(sql: "UPDATE achievementAward SET rule = 'getting-things-done@0'")
    }
    #expect(try store.evaluateAchievements(calendar: calendar, now: now).isEmpty)
    let award = try #require(try store.achievementAwards().first)
    #expect(award.rule == "getting-things-done@0")
    #expect(award.earnedAt == base.addingTimeInterval(10 * 3600))
  }

  @Test func oneEvaluationMovesADateEarlierAndStillAwardsWhatFollows() throws {
    let store = try Store.inMemory()
    let base = Self.date("2026-11-02T09:00:00Z")
    func done(_ hours: Double) throws {
      let id = try task(store, at: base)
      try store.record(
        HistoryRecord(
          taskId: id, projectId: nil, kind: .done, at: base.addingTimeInterval(hours * 3600)))
    }
    _ = try store.evaluateAchievements(calendar: calendar, now: base)
    for hour in 1...10 { try done(Double(hour)) }
    let now = base.addingTimeInterval(20 * 3600)
    _ = try store.evaluateAchievements(calendar: calendar, now: now)
    // Two late completions from before them, and a Daily Planning later on, found together.
    try done(0)
    try done(0.5)
    let planned = base.addingTimeInterval(15 * 3600)
    try store.logRitual(.dailyPlanning, trigger: planned, outcome: .done, at: planned)
    let added = try store.evaluateAchievements(calendar: calendar, now: now)
    #expect(added.map(\.badgeID) == ["first-light"])
    #expect(
      try store.achievementAwards().map(\.earnedAt) == [base.addingTimeInterval(8 * 3600), planned])
  }

  @Test func anAwardEarnedTheMomentAchievementsTurnOnIsNotBackfill() throws {
    let store = try Store.inMemory()
    let on = Self.date("2026-11-02T09:00:00Z")
    try store.logRitual(.dailyPlanning, trigger: on, outcome: .done, at: on)
    let added = try store.evaluateAchievements(calendar: calendar, now: on)
    #expect(added.map(\.badgeID) == ["first-light"])
    #expect(added.map(\.backfill) == [false])
  }

  @Test func hiddenBadgesStayInvisibleUntilEarnedAndOffSilencesPendingSpeech() throws {
    let store = try Store.inMemory()
    let base = Self.date("2026-11-13T12:00:00Z")
    let initial = try store.achievementStatuses(calendar: calendar)
    #expect(initial.count == 23 && initial.allSatisfy { !$0.badge.isHidden })
    #expect(initial.allSatisfy { $0.earned.isEmpty })
    _ = try store.evaluateAchievements(calendar: calendar, now: base)
    try store.logRitual(.shutdown, trigger: base, outcome: .done, at: base.addingTimeInterval(60))
    let unlocked = try store.evaluateAchievements(
      calendar: calendar, now: base.addingTimeInterval(120))
    // Friday 13 November: Lights Out and Black Cat together, both found live.
    #expect(Set(unlocked.map(\.badgeID)) == ["lights-out", "black-cat"])
    #expect(unlocked.allSatisfy { !$0.backfill })
    let statuses = try store.achievementStatuses(calendar: calendar)
    #expect(statuses.count == 24 && statuses.contains { $0.badge.id == "black-cat" })
    #expect(try store.pendingAchievementAnnouncements().count == 2)
    try store.markAchievementsAnnounced(unlocked.filter { $0.badgeID == "black-cat" })
    #expect(try store.pendingAchievementAnnouncements().map(\.badgeID) == ["lights-out"])

    // Off: pending speech goes; earned dates stay. What happened meanwhile is backfill.
    try store.pauseAchievements()
    #expect(try store.pendingAchievementAnnouncements().isEmpty)
    let later = base.addingTimeInterval(86400)
    try store.logRitual(.dailyPlanning, trigger: later, outcome: .done, at: later)
    let back = try store.evaluateAchievements(
      calendar: calendar, now: later.addingTimeInterval(3600))
    #expect(back.map(\.badgeID) == ["first-light"] && back.allSatisfy(\.backfill))
    #expect(back.first?.earnedAt == later)
    #expect(try store.achievementAwards().count == 3)
  }

  /// An award as the ledger stores it.
  func award(
    _ badge: String, tier: Int = 1, evidence: String, backfill: Bool = false,
    announced: Bool = false
  ) -> AchievementAward {
    let at = Self.date("2026-11-13T12:00:00Z")
    return AchievementAward(
      row: Row([
        "badgeId": badge, "tier": tier, "threshold": 1, "earnedAt": at, "utcOffset": 3600,
        "evidence": evidence, "rule": "\(badge)@1", "discoveredAt": at, "backfill": backfill,
        "announced": announced,
      ]))
  }

  @Test func oneActionsUnlocksAnnounceOnceAndNameTheActionOnlyWhenShared() {
    let done = UUID()
    let other = UUID()
    let ritual = "ritualLog:\(UUID().uuidString)"
    // A Done that crosses two badges: both speak, and the bubble belongs to that Done.
    let fromDone = AchievementAward.announcement([
      award("getting-things-done", evidence: "history:\(done.uuidString)"),
      award("plot-twist", evidence: "history:\(done.uuidString)"),
    ])
    #expect(fromDone.awards.map(\.tierID) == ["getting-things-done-t1", "plot-twist-t1"])
    #expect(fromDone.earnedBy == done)
    // Awards from two actions, or one without a history row, name no action.
    #expect(
      AchievementAward.announcement([
        award("getting-things-done", evidence: "history:\(done.uuidString)"),
        award("second-wind", evidence: "history:\(other.uuidString)"),
      ]).earnedBy == nil)
    #expect(
      AchievementAward.announcement([award("north-star", evidence: "goal:x")]).earnedBy == nil)

    // The ritual's own reaction speaks for an ordinary tier; a surprise speaks, first, and a
    // top tier speaks too. Backfill and spoken awards stay silent.
    let shutdown = AchievementAward.announcement([
      award("lights-out", evidence: ritual),
      award("lights-out", tier: 4, evidence: ritual),
      award("black-cat", evidence: ritual),
      award("first-light", evidence: ritual, backfill: true),
      award("change-of-plan", evidence: "history:\(other.uuidString)", announced: true),
    ])
    #expect(shutdown.awards.map(\.tierID) == ["black-cat-t1", "lights-out-t4"])
    #expect(shutdown.awards.map(\.isTopTier) == [false, true])
    #expect(shutdown.earnedBy == nil)
  }

  @Test func aGoalsOwnReactionsSpeakForItsOrdinaryTiersAndBackfillStaysSilent() {
    let goal = "goal:\(UUID().uuidString)"
    // A check-in, dropping a goal and achieving one already get the guide's reaction, so their
    // ordinary tiers stay silent; achieving the third goal is the top tier and speaks.
    let goals = AchievementAward.announcement([
      award("honest-paws", evidence: "goalCheckIn:\(UUID().uuidString)"),
      award("graceful-exit", evidence: goal),
      award("achieved", evidence: goal),
      award("achieved", tier: 3, evidence: goal),
    ])
    #expect(goals.awards.map(\.tierID) == ["achieved-t3"])
    // A Done's award found again by backfill stays silent too.
    let done = UUID()
    #expect(
      AchievementAward.announcement([
        award("second-wind", evidence: "history:\(done.uuidString)", backfill: true)
      ]).awards.isEmpty)
    // Only a history row is an action; other evidence that ends in an ID names none.
    #expect(award("ship-it", evidence: "history:\(done.uuidString)").actionID == done)
    #expect(award("ship-it", evidence: "project:\(done.uuidString)").actionID == nil)
  }

  // MARK: Observation

  final class Box<Value>: @unchecked Sendable {
    let lock = NSLock()
    var value: Value
    init(_ value: Value) { self.value = value }
    func with<T>(_ body: (inout Value) -> T) -> T { lock.withLock { body(&value) } }
  }

  @Test func commitsDuringAnEvaluationCoalesceAndStopCancelsTheQueuedOne() throws {
    let store = try Store(path: path())
    let base = Self.date("2026-11-02T09:00:00Z")
    let evaluations = Box(0)
    // The evaluation whose clock read holds the monitor's queue until the test releases it.
    let holdAt = Box(1)
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    let monitor = AchievementMonitor(
      store: store, calendar: { [calendar] in calendar },
      clock: {
        let count = evaluations.with {
          $0 += 1
          return $0
        }
        if count == holdAt.with({ $0 }) {
          entered.signal()
          release.wait()
        }
        return base
      },
      onUnlock: { _ in })
    func skippedShutdown(_ minutes: Double) throws {
      let at = base.addingTimeInterval(minutes * 60)
      try store.logRitual(.shutdown, trigger: at, outcome: .skipped, at: at)
    }
    monitor.start()
    #expect(entered.wait(timeout: .now() + 10) == .success)
    // Two commits while the first evaluation runs queue one more evaluation, not two.
    try skippedShutdown(1)
    try skippedShutdown(2)
    release.signal()
    monitor.waitUntilIdle()
    #expect(evaluations.with { $0 } == 2)
    // A refresh evaluates again; stopping while it runs drops the one a commit queued meanwhile.
    holdAt.with { $0 = 3 }
    monitor.refresh()
    let refreshed = entered.wait(timeout: .now() + 10) == .success
    #expect(refreshed)
    try skippedShutdown(3)
    monitor.stop()
    if refreshed { release.signal() }
    monitor.waitUntilIdle()
    #expect(evaluations.with { $0 } == 3)
  }

  @Test func commitsWakeTheEvaluatorAndAwardWritesDont() throws {
    let store = try Store(path: path())
    let base = Self.date("2026-11-02T09:00:00Z")
    let evaluations = Box(0)
    let unlocks = Box<[[String]]>([])
    let monitor = AchievementMonitor(
      store: store, calendar: { [calendar] in calendar },
      clock: {
        evaluations.with { $0 += 1 }
        return base
      },
      onUnlock: { awards in unlocks.with { $0.append(awards.map(\.badgeID)) } })
    monitor.start()
    monitor.waitUntilIdle()
    #expect(evaluations.with { $0 } == 1)
    try store.logRitual(.shutdown, trigger: base, outcome: .skipped, at: base)
    monitor.waitUntilIdle()
    #expect(evaluations.with { $0 } == 2)
    #expect(unlocks.with { $0 }.isEmpty)
    try store.logRitual(.shutdown, trigger: base, outcome: .done, at: base.addingTimeInterval(60))
    monitor.waitUntilIdle()
    // The award insert didn't wake it again.
    #expect(evaluations.with { $0 } == 3)
    #expect(unlocks.with { $0 } == [["lights-out", "the-cat-came-back"]])
    // A write to a table it doesn't track, such as a task save, doesn't either.
    try store.save(TaskRecord(inbox: "Note", at: base), at: base)
    monitor.waitUntilIdle()
    #expect(evaluations.with { $0 } == 3)
    monitor.stop()
    try store.logRitual(
      .dailyPlanning, trigger: base, outcome: .done, at: base.addingTimeInterval(120))
    monitor.waitUntilIdle()
    #expect(evaluations.with { $0 } == 3)
    #expect(try store.achievementAwards().count == 2)
    // Starting again replays what it missed.
    monitor.start()
    monitor.waitUntilIdle()
    #expect(unlocks.with { $0 }.last == ["first-light"])
  }

  // MARK: Acceptance: the same records give the same dates however they are found

  /// One owner's fortnight through the real write paths, as steps at fixed times.
  struct Script {
    let work: Area
    let gregorian: Calendar
    static let day1 = AchievementStoreTests.date("2026-11-02T08:00:00Z")

    func at(_ day: Int, _ hour: Double) -> Date {
      Self.day1.addingTimeInterval(Double(day - 1) * 86400 + (hour - 8) * 3600)
    }

    /// The steps, each with the time the clock shows while it runs.
    func steps(_ store: Store, _ reminders: FakeReminders) -> [(Date, () throws -> Void)] {
      let service = TaskService(store: store, reminders: reminders)
      func id(_ title: String) throws -> UUID {
        try #require(try store.tasks().first { $0.title == title }).id
      }
      func clarify(_ title: String, at time: Date) throws {
        try service.clarify(
          try id(title), Clarification(title: title, outcome: .next, areaID: work.id), now: time)
      }
      var steps: [(Date, () throws -> Void)] = []
      func step(_ time: Date, _ body: @escaping () throws -> Void) { steps.append((time, body)) }
      step(at(1, 8)) {
        try store.save(AreaRecord(work, at: at(1, 8)), at: at(1, 8))
        let titles = (0..<12).map { "T\($0)" } + ["Dup"]
        try service.capture(titles.joined(separator: "\n"), calendar: gregorian, now: at(1, 8))
        for (index, title) in titles.enumerated() {
          try clarify(title, at: at(1, 8.1 + Double(index) / 100))
        }
      }
      step(at(1, 8.5)) {
        try store.logRitual(.dailyPlanning, trigger: at(1, 8.5), outcome: .done, at: at(1, 8.5))
      }
      for index in 0..<9 {
        step(at(1, 9 + Double(index))) {
          try service.complete(try id("T\(index)"), now: at(1, 9 + Double(index)))
        }
      }
      step(at(1, 18)) {
        try store.logRitual(.shutdown, trigger: at(1, 18), outcome: .skipped, at: at(1, 18))
      }
      step(at(2, 9)) { try service.setStatus(try id("T9"), .someday, now: at(2, 9)) }
      step(at(2, 10)) { try service.setStatus(try id("T9"), .next, now: at(2, 10)) }
      // A duplicate merged into the task brought back from Someday.
      step(at(2, 11)) { try service.merge(try id("Dup"), into: try id("T9"), now: at(2, 11)) }
      step(at(3, 9)) {
        let goal = GoalRecord(Goal(name: "Run", areaID: work.id, horizon: .thisYear), at: at(3, 9))
        try store.save(goal, at: at(3, 9))
        try store.record(
          GoalCheckIn(goalID: goal.id, rating: .slow, note: "Knee hurts", at: at(3, 10)))
      }
      // Two Weekly Reviews in one week.
      step(at(3, 11)) {
        try store.logRitual(.weeklyReview, trigger: at(3, 11), outcome: .done, at: at(3, 11))
      }
      step(at(5, 11)) {
        try store.logRitual(.weeklyReview, trigger: at(5, 11), outcome: .done, at: at(5, 11))
      }
      step(at(5, 18)) {
        try store.logRitual(.shutdown, trigger: at(5, 18), outcome: .done, at: at(5, 18))
      }
      step(at(6, 9)) { try service.complete(try id("T11"), now: at(6, 9)) }
      // T10 was done in Reminders on day 1; the sync that brings it runs on day 7.
      step(at(7, 9)) {
        let entries = try store.tasks().compactMap { task -> ReminderEntry? in
          guard let reminderID = task.reminderID, let item = reminders.items[reminderID] else {
            return nil
          }
          let late = task.title == "T10"
          return ReminderEntry(
            id: reminderID, listID: item.listID, title: item.title, notes: item.notes,
            isCompleted: item.completed || late, completionDate: late ? at(1, 9.5) : nil)
        }
        try store.apply(
          try store.reconcile(reminders: entries, roles: [:], projectAreas: [:], now: at(7, 9)),
          at: at(7, 9))
      }
      return steps
    }
  }

  final class Clock: @unchecked Sendable {
    let lock = NSLock()
    var now = Date()
    func read() -> Date { lock.withLock { now } }
    func set(_ date: Date) { lock.withLock { now = date } }
  }

  enum Timeline: CaseIterable { case live, restart, offPeriod, backfill }

  /// Runs the script one way and returns every award, its unlock batches, and Now before and
  /// after the last evaluation.
  func run(_ timeline: Timeline) throws -> (
    awards: [AchievementAward], unlocks: [AchievementAward], nowUnchanged: Bool
  ) {
    let path = path()
    defer { try? FileManager.default.removeItem(atPath: path) }
    let reminders = FakeReminders()
    let clock = Clock()
    clock.set(Script.day1.addingTimeInterval(-3600))
    let unlocks = Box<[AchievementAward]>([])
    var store = try Store(path: path)
    func monitor(_ store: Store) -> AchievementMonitor {
      AchievementMonitor(
        store: store, calendar: { [calendar] in calendar }, clock: clock.read,
        onUnlock: { awards in unlocks.with { $0 += awards } })
    }
    var current = monitor(store)
    if timeline != .backfill { current.start() }
    current.waitUntilIdle()
    let script = Script(work: work, gregorian: gregorian)
    var steps = script.steps(store, reminders)
    var index = 0
    while index < steps.count {
      if timeline == .restart && index == 8 {
        current.stop()
        current.waitUntilIdle()
        // As a relaunch: the old connection is closed before the new one opens.
        try (store.writer as? DatabasePool)?.close()
        store = try Store(path: path)
        // The remaining steps write through the reopened database.
        steps = script.steps(store, reminders)
        current = monitor(store)
        current.start()
      }
      if timeline == .offPeriod && index == 6 {
        current.stop()
        try store.pauseAchievements()
      }
      let (time, body) = steps[index]
      clock.set(time)
      try body()
      current.waitUntilIdle()
      if timeline == .offPeriod && index == 14 {
        current.start()
        current.waitUntilIdle()
      }
      index += 1
    }
    let context = {
      try store.engineContext(now: clock.read(), calendar: gregorian, workHours: [], events: [])
    }
    let before = try context().nowView()
    if timeline == .backfill {
      unlocks.with { $0 += try! store.evaluateAchievements(calendar: calendar, now: clock.read()) }
    }
    current.refresh()
    current.waitUntilIdle()
    let after = try context().nowView()
    current.stop()
    return (try store.achievementAwards(), unlocks.with { $0 }, before == after)
  }

  @Test func liveRestartOffPeriodAndBackfillGiveTheSameEarnedDates() throws {
    let script = Script(work: work, gregorian: gregorian)
    var results: [Timeline: [String: Date]] = [:]
    for timeline in Timeline.allCases {
      let (awards, unlocks, nowUnchanged) = try run(timeline)
      let dates = Dictionary(
        uniqueKeysWithValues: awards.map { ("\($0.badgeID)#\($0.tier)", $0.earnedAt) })
      results[timeline] = dates
      // Each tier was announced at most once, and every award reached the guide.
      let keys = unlocks.map { "\($0.badgeID)#\($0.tier)" }
      #expect(Set(keys).count == keys.count, "\(timeline)")
      #expect(Set(keys) == Set(dates.keys), "\(timeline)")
      #expect(nowUnchanged, "\(timeline)")
    }
    let live = try #require(results[.live])
    for timeline in Timeline.allCases { #expect(results[timeline] == live, "\(timeline)") }

    // The late Reminders completion moved the tenth completion from T11 on day 6 to T8 on day 1.
    #expect(live["getting-things-done#1"] == script.at(1, 17))
    #expect(live["inbox-zero#1"] == script.at(1, 8.22))
    #expect(live["first-light#1"] == script.at(1, 8.5))
    #expect(live["second-wind#1"] == script.at(2, 10))
    #expect(live["seeing-double#1"] == script.at(2, 11))
    #expect(live["rascals-keep-pile#1"] == script.at(2, 11))
    #expect(live["north-star#1"] == script.at(3, 9))
    #expect(live["dear-future-me#1"] == script.at(3, 10))
    #expect(live["honest-paws#1"] == script.at(3, 10))
    #expect(live["closing-the-loop#1"] == script.at(3, 11))
    #expect(live["sunday-best#1"] == script.at(3, 11) && live["sunday-best#2"] == nil)
    #expect(live["lights-out#1"] == script.at(5, 18))
    #expect(live["the-cat-came-back#1"] == script.at(5, 18))
    #expect(live["yorus-night-shift#1"] == script.at(5, 18))
    #expect(live.count == 14)
  }
}
