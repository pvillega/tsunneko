import Foundation
import TaskPriorityCore
import TaskPriorityGuide
import TaskPriorityStore

/// The guide (Tsunneko): fills a `GuideSnapshot` from what the app already computes and asks the
/// engine what to say. It speaks only while the menu is open (C24: no notifications of its own).
extension AppModel {
  static let guidePacks: [GuidePack] = (try? GuidePack.bundled()) ?? []
  /// Lines every guide can say, pooled with the chosen guide's own.
  static let guideGeneric: GuideLines = (try? GuidePack.generic()) ?? [:]

  /// The chosen pack, or nil when the guide is off.
  var guidePack: GuidePack? {
    let id = settings.guidePackID
    if id == "" { return nil }
    return Self.guidePacks.first { $0.id == id } ?? Self.guidePacks.first
  }

  static let guideMemoryKey = "guide.memory"

  private var guideMemory: GuideMemory {
    get {
      UserDefaults.app.data(forKey: Self.guideMemoryKey)
        .flatMap { try? JSONDecoder().decode(GuideMemory.self, from: $0) } ?? GuideMemory()
    }
    set {
      if let data = try? JSONEncoder().encode(newValue) {
        UserDefaults.app.set(data, forKey: Self.guideMemoryKey)
      }
    }
  }

  /// The menu just opened: start a new opening and maybe say something.
  /// Before setup there are no areas or capacity to judge, so the guide waits for it.
  func guideMenuOpened(inboxOpen: Bool) {
    let now = AppClock.now
    guideOpenedAt = now
    guideMenuOpen = true
    inboxPaneOpen = inboxOpen
    updateDaysAway(now)
    guard !needsOnboarding else { return }
    recordPickShown(at: now)
    // A reaction to something done outside the menu speaks now, unless it is over 2 hours old.
    // Achievements unlocked meanwhile wait in the guide's memory instead, and speak first.
    let pending = guidePending.flatMap { now.timeIntervalSince($0.at) < 2 * 3600 ? $0.event : nil }
    guidePending = nil
    guideSpeak(events: pending.map { [$0] } ?? [])
  }

  func guideMenuClosed() { guideMenuOpen = false }

  /// Reacts to an action. With the menu closed there is nowhere to speak, so the reaction waits
  /// for the next opening; only the latest one is kept.
  func guideReact(_ event: GuideEvent) {
    if guideMenuOpen {
      guideSpeak(events: [event])
    } else {
      guidePending = (event, AppClock.now)
    }
  }

  /// The achievements engine calls this with everything one evaluation unlocked, so a burst
  /// gives one bubble (`announceAchievements`). The unlocks wait in the guide's saved memory, so
  /// they survive a closed menu and a relaunch; with the guide off nothing is kept.
  ///
  /// `earnedBy` is the history row of the action that earned them, as in an award's
  /// `history:<id>` evidence; for a Done in the menu it is that Done's `completionID`. Only then
  /// does the bubble replace that Done's reaction instead of counting as a second bubble.
  func guideAchievementsUnlocked(_ unlocks: [GuideAchievement], earnedBy action: UUID? = nil) {
    guard guidePack != nil, !unlocks.isEmpty else { return }
    if guideMenuOpen {
      guideSpeak(
        events: unlocks.map {
          .achievementUnlocked(id: $0.id, name: $0.name, adoration: $0.adoration)
        }, action: action)
    } else {
      var memory = guideMemory
      for unlock in unlocks { memory.queue(unlock, at: AppClock.now) }
      guideMemory = memory
    }
  }

  /// Achievements turned off: unlocks still waiting for the guide are never said.
  func guideDropAchievements() {
    var memory = guideMemory
    memory.dropQueuedAchievements()
    guideMemory = memory
  }

  static let guideLastOpenedKey = "guide.lastOpened"

  /// On the first opening of a day, how many days it has been since an earlier day's opening.
  private func updateDaysAway(_ now: Date) {
    let calendar = Calendar.current
    if let last = UserDefaults.app.object(forKey: Self.guideLastOpenedKey) as? Date,
      !calendar.isDate(last, inSameDayAs: now)
    {
      guideDaysAway =
        calendar.dateComponents(
          [.day], from: calendar.startOfDay(for: last), to: calendar.startOfDay(for: now)
        ).day
    }
    UserDefaults.app.set(now, forKey: Self.guideLastOpenedKey)
  }

  /// Asks the engine, and shows its bubble if it has one.
  /// `action` names the action the events come from (`GuideEngine.decide`).
  func guideSpeak(events: [GuideEvent], action: UUID? = nil) {
    guard let pack = guidePack, let opened = guideOpenedAt else { return }
    let now = AppClock.now
    let engine = GuideEngine(
      pack: pack, generic: Self.guideGeneric, settings: settings.guide, calendar: .current)
    var memory = guideMemory
    let snapshot = guideSnapshot(opened: opened, now: now)
    let bubble: GuideBubble?
    if AppClock.fixed != nil {
      // With the clock frozen by TP_NOW, the line choice repeats too, so screenshots match.
      var random = AppClock.SeededRandom()
      bubble = engine.decide(
        snapshot, events: events, memory: &memory, now: now, action: action?.uuidString,
        shown: guideBubble, using: &random)
    } else {
      bubble = engine.decide(
        snapshot, events: events, memory: &memory, now: now, action: action?.uuidString,
        shown: guideBubble)
    }
    guideMemory = memory
    if let bubble { guideBubble = bubble }
  }

  /// "Not today": the bubble's trigger stays quiet until tomorrow morning.
  func guideMuteToday() {
    guard let bubble = guideBubble else { return }
    let calendar = Calendar.current
    let tomorrow = calendar.date(
      byAdding: .day, value: 1, to: calendar.startOfDay(for: AppClock.now))!
    var memory = guideMemory
    memory.mute(bubble.trigger, until: tomorrow)
    guideMemory = memory
    guideBubble = nil
  }

  /// Done from the menu: completes the task, then lets the guide react.
  func guideCompleted(_ id: UUID, source: ActionSource = .now) {
    guard let record = self.record(id) else { return complete(id, source: source) }
    let wasDone = record.status == .done
    let completionID = UUID()
    complete(id, completionID: completionID, source: source)
    guard !wasDone, self.record(id)?.status == .done else { return }
    askAboutEstimate(record, completionID: completionID)
    var estimate: EstimateRange?
    if let min = record.estimateMin, let likely = record.estimateLikely,
      let max = record.estimateMax
    {
      estimate = EstimateRange(min: min, likely: likely, max: max)
    }
    let task = GuideTask(id: record.id.uuidString, title: record.title)
    guideSpeak(
      events: [.completed(task, createdAt: record.createdAt, estimate: estimate)],
      action: completionID)
  }

  func guideSnapshot(opened: Date, now: Date) -> GuideSnapshot {
    var snapshot = GuideSnapshot(menuOpenedAt: opened)
    let calendar = Calendar.current
    guard let context = try? engineContext(now: now) else { return snapshot }
    let names = Dictionary(projects.map { ($0.id, $0.name) }) { first, _ in first }
    let guideTask = { (task: TaskItem) in GuideTask(id: task.id.uuidString, title: task.title) }

    snapshot.applyWorkHours(
      context, workDays: settings.workDays, startMinute: settings.workStartMinute,
      endMinute: settings.workEndMinute)
    snapshot.applyStreaksPause(
      context, workDays: settings.workDays, streaks: streaks(at: now),
      rituals: Set(settings.rituals.map(\.kind)))
    let day = calendar.startOfDay(for: now)
    if inboxPaneOpen { snapshot.openScreen = .inbox }
    if let ritual = activeRitual { snapshot.openScreen = .ritual(ritual) }

    let view = context.nowView()
    if case .commitment = view.decision { snapshot.commitmentInProgress = true }
    if case .nothing = view.decision { snapshot.nowIsEmpty = true }
    snapshot.missedAppointments = view.missed.compactMap { task in
      task.time.map { .init(task: guideTask(task), due: $0) }
    }
    snapshot.deadlinesPassed = context.tasks.compactMap { task in
      guard task.status == .next, let deadline = task.deadline, deadline < now else { return nil }
      return .init(task: guideTask(task), due: deadline)
    }
    if case .task(let pick) = view.decision {
      let area = context.areas.first { $0.id == pick.task.areaID }
      snapshot.pick = .init(
        task: guideTask(pick.task), likelyMinutes: pick.task.estimate?.likely,
        projectName: pick.task.projectID.flatMap { names[$0] }, isFreeTime: area?.kind == .freeTime)
      if pick.reason == .cueDue, let time = pick.task.time {
        snapshot.cuesDue = [.init(task: guideTask(pick.task), at: time)]
      }
    }
    let kinds = Dictionary(context.areas.map { ($0.id, $0.kind) }) { first, _ in first }
    snapshot.starving = view.waiting.map { project in
      .init(
        projectID: project.id, name: project.name, isWork: kinds[project.areaID] == .work,
        unseenDays: context.unseenDays(project), share: project.share)
    }

    let timeline = context.dayTimeline()
    snapshot.minutesUntilTakeover = timeline.minutesUntilLeave
    if let next = timeline.next {
      let id: String
      var travel: Int?
      switch next.commitment {
      case .event(let event):
        id = "\(event.key.seriesID)@\(event.key.occurrenceDate.timeIntervalSince1970)"
        travel = event.travelMinutes
      case .appointment(let task):
        id = task.id.uuidString
      }
      snapshot.nextCommitment = .init(
        id: id, title: next.commitment.title, takeover: next.leaveBy, travelMinutes: travel)
    }

    snapshot.followUpsDue = waitingFor.compactMap { record in
      guard let followUp = record.followUp, followUp <= now else { return nil }
      return .init(
        task: GuideTask(id: record.id.uuidString, title: record.title), at: followUp,
        person: record.waitingFor)
    }
    snapshot.dueRituals = dueRituals(at: now).map {
      .init(kind: $0.ritual.kind, trigger: $0.trigger, expiryHours: $0.ritual.expiryHours)
    }
    snapshot.limitWarnings = warnings(at: now)
    snapshot.capacityLoad = capacityThisWeek(at: now).map(\.load)
    snapshot.areaNames = Dictionary(areas.map { ($0.id, $0.name) }) { first, _ in first }
    let inbox = self.inbox
    snapshot.inboxCount = inbox.count
    snapshot.oldestInboxItem = inbox.map(\.createdAt).min()

    let week = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? day
    // A done that a reopen undid does not count, as in stats.
    let undone = (try? store.undoneHistoryIDs()) ?? []
    let allHistory = ((try? store.history(since: .distantPast)) ?? []).filter {
      !undone.contains($0.id)
    }
    let history = allHistory.filter { $0.at >= min(week, day) }
    snapshot.stats = GuideStats(
      doneAt: allHistory.filter { $0.kind == .done }.map(\.at), workDays: settings.workDays,
      daysOff: Set(
        daysOff(at: now).filter { !$0.isHalf }.map { calendar.startOfDay(for: $0.day) }),
      now: now, calendar: calendar)
    // The streak the guide celebrates is the Stats tab's "A task done" run, safety nets included.
    if let run = streaks(at: now).first(where: { $0.kind == .taskDone }) {
      snapshot.stats.streakDays = run.current
    }
    snapshot.daysAway = guideDaysAway
    snapshot.doneToday = history.filter { $0.kind == .done && $0.at >= day }.count
    snapshot.doneThisWeek = history.filter { $0.kind == .done && $0.at >= week }.count
    let activity = history.filter { $0.kind == .done || $0.kind == .worked }.map(\.at).max()
    snapshot.lastActivity = [activity, lastWake].compactMap { $0 }.max()
    let snoozes = Dictionary(grouping: history.filter { $0.kind == .snoozed }.compactMap(\.taskId))
    { $0 }
    if let id = snoozes.first(where: { $0.value.count >= 3 })?.key, let record = record(id),
      record.status == .next
    {
      snapshot.repeatedlySnoozed = GuideTask(id: id.uuidString, title: record.title)
    }
    return snapshot
  }
}
