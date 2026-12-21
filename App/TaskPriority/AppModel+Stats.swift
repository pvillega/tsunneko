import AppKit
import Foundation
import TaskPriorityCore
import TaskPriorityStore

/// Stats: what the app records on each sync, and the reports the Stats tab and the CSV read.
/// The numbers themselves are computed in `StatsEngine` from the event log.
extension AppModel {
  /// Weeks start on the Mac's first weekday; years on the Annual Review date.
  nonisolated static func statsConfig(_ settings: AppSettings) -> StatsConfig {
    StatsConfig(
      calendar: StatsCalendar(
        firstWeekday: Calendar.current.firstWeekday, yearStart: settings.annualReview),
      timeZone: .current)
  }

  var statsConfig: StatsConfig { Self.statsConfig(settings) }

  /// The period of `kind` that is `offset` periods back (0 is the current one).
  func statsReport(_ kind: StatPeriodKind, offset: Int, at now: Date) -> StatsReport? {
    _ = revision
    return try? store.statsReport(kind, offset: offset, config: statsConfig, now: now)
  }

  /// Runs after each sync: missed deadlines and appointments, starving projects, expired
  /// rituals, the inbox size, the task Now shows (the menu bar shows it too) and the calendar
  /// load of days that have ended.
  func recordStats(at now: Date) {
    guard let context = try? engineContext(now: now) else { return }
    let config = statsConfig
    let rituals = settings.rituals
    try? store.recordStatsTick(
      context: context, rituals: rituals, inboxCount: inbox.count, config: config)
    // The menu-bar title shows the pick only when that setting is on (it is by default).
    if UserDefaults.app.object(forKey: MenuBarTitle.enabledKey) as? Bool ?? true {
      try? store.recordPickShown(context.nowView().decision, at: now, config: config)
    }
    recordCalendarDays(context: context, now: now)
  }

  /// Records the Now pick when the menu opens, so a pick seen between syncs counts.
  func recordPickShown(at now: Date) {
    guard let view = nowView(at: now) else { return }
    try? store.recordPickShown(view.decision, at: now, config: statsConfig)
  }

  /// The day's plan, when Daily planning saves an order.
  func recordPlan(_ order: [UUID]) {
    try? store.recordPlan(order, at: AppClock.now, config: statsConfig)
  }

  /// Days that ended since the last sample, read once from Calendar: the oldest 60 outstanding
  /// per sync, so a long gap catches up over a few syncs instead of skipping days. Stops at the
  /// first failed write, to retry that day next time.
  private func recordCalendarDays(context: EngineContext, now: Date) {
    let calendar = Calendar.current
    let today = LocalDay(now, calendar: calendar)
    let sampled: LocalDay?
    let logStart: LocalDay?
    do {
      sampled = try store.calendarSampledThrough()
      logStart = try store.statsLogStart(statsConfig)
    } catch {
      return
    }
    guard let first = sampled.map({ $0.adding(days: 1) }) ?? logStart else { return }
    var day = first
    while day < today && day < first.adding(days: 60) {
      let interval = DateInterval(
        start: day.start(in: calendar), end: day.adding(days: 1).start(in: calendar))
      let load = context.calendarLoad(travel.apply(to: bridge.events(in: interval)), on: day)
      do {
        try store.recordCalendarDay(day, load: load, at: now)
      } catch {
        return
      }
      day = day.adding(days: 1)
    }
  }

  /// Settings › General: ask after Done whether an estimated task took about as long as planned.
  static let estimateTapKey = "stats.estimateTap"

  /// Shows the estimate question for a task just marked Done, when the setting is on and the
  /// task had an estimate.
  func askAboutEstimate(_ record: TaskRecord, completionID: UUID) {
    guard UserDefaults.app.bool(forKey: Self.estimateTapKey), record.estimateLikely != nil else {
      return
    }
    estimatePrompt = EstimatePrompt(completionID: completionID, title: record.title)
  }

  /// Records the answer for the Done that asked. A prompt whose task was reopened since is
  /// stale; it closes without recording anything.
  func answerEstimate(_ feedback: EstimateFeedback) {
    guard let prompt = estimatePrompt else { return }
    estimatePrompt = nil
    do {
      try service.recordEstimateFeedback(feedback, completionID: prompt.completionID)
      changed()
    } catch TaskServiceError.feedbackUnavailable {
    } catch {
      lastError = String(describing: error)
    }
  }

  /// Every habit streak as of `now`, worked out once per change and day.
  func streaks(at now: Date) -> [Streak] {
    let key = "\(revision) \(LocalDay(now, calendar: .current).iso)"
    if let cached = streakCache, cached.key == key { return cached.value }
    let value =
      (try? store.streaks(
        config: statsConfig, now: now, workDays: settings.workDays, holidays: daysOff(at: now)))
      ?? []
    streakCache = (key, value)
    return value
  }

  /// MCP reads completions and stored holidays fresh, sharing only the calendar scan.
  nonisolated func mcpStreaks(at now: Date) throws -> [Streak] {
    let settings = AppSettings.load()
    return try store.streaks(
      config: Self.statsConfig(settings), now: now, workDays: settings.workDays,
      holidays: try calendarHolidays(at: now, settings: settings))
  }

  /// Holidays stored in the app, plus each day of calendar time off since stats data starts,
  /// through today. Streaks and the guide pause on these, as on a day that is not a work day.
  /// Kept per change and day, since the guide asks on every menu opening.
  func daysOff(at now: Date) -> [Holiday] {
    let key = "\(revision) \(LocalDay(now, calendar: .current).iso)"
    if let cached = daysOffCache, cached.key == key { return cached.value }
    guard let holidays = try? store.holidays() + calendarHolidays(at: now, settings: settings)
    else { return [] }
    daysOffCache = (key, holidays)
    return holidays
  }

  private nonisolated func calendarHolidays(at now: Date, settings: AppSettings) throws -> [Holiday]
  {
    let calendar = Calendar.current
    guard let start = try store.statsLogStart(Self.statsConfig(settings)) else { return [] }
    let context = EngineContext(
      now: now, calendar: calendar,
      commitmentCalendarIDs: settings.commitmentCalendarIDs.isEmpty
        ? nil : settings.commitmentCalendarIDs,
      marks: try store.marks(), classifications: try store.classifications())
    return calendarDaysOff.days(since: start.start(in: calendar), context: context)
  }

  func rebuildStats() async throws {
    let now = AppClock.now
    try await Task.detached { [store, statsConfig] in
      try store.refreshStats(statsConfig, now: now, forceRebuild: true)
    }.value
    revision += 1
  }

  /// Settings › Data: saves every stats period as CSV where the owner chooses.
  func exportStatsCSV() {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.commaSeparatedText]
    let date = AppClock.now.formatted(.iso8601.year().month().day())
    panel.nameFieldStringValue = "Tsunneko stats \(date).csv"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    let now = AppClock.now
    let streaks = streaks(at: now)
    perform {
      let csv = try store.statsCSV(config: statsConfig, now: now, streaks: streaks)
      try csv.write(to: url, atomically: true, encoding: .utf8)
    }
  }
}

/// The question after a Done: shorter, about right or longer than the estimate.
struct EstimatePrompt: Equatable {
  let completionID: UUID
  let title: String
}
