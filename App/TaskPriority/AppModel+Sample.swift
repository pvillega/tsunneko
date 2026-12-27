import Foundation
import TaskPriorityCore

/// The fake data set as it looks after onboarding, for screenshots and snapshot tests: without it
/// a new data folder has no areas or list roles, so every screen shows its empty state.
extension AppModel {
  /// `TP_SETUP=sample` on fake data sets up a new data folder with `setUpSample()` at launch.
  static let setsUpSample =
    DataSource.current == .fake && ProcessInfo.processInfo.environment["TP_SETUP"] == "sample"

  /// Does what onboarding would on the sample lists and calendars, then adds a goal, the last
  /// working day's Daily planning (so the gallery has an earned badge, First Light) and two inbox
  /// items. Only on fake data that has no areas yet.
  func setUpSample() async {
    guard fakeData != nil, needsOnboarding else { return }
    seedDefaultAreas()
    // The calendar step fills these in when it appears.
    prefillClassifications(calendarSeries())
    guard let work = areas.first(where: { $0.kind == .work }),
      let personal = areas.first(where: { $0.kind == .personal }),
      let free = areas.first(where: { $0.kind == .freeTime })
    else { return }
    _ = await applyOnboarding(
      [
        "list-work": .area(work.id),
        "list-home": .area(personal.id),
        "list-errands": .newProject(name: "Errands", areaID: personal.id),
        "list-lisbon": .newProject(name: "Lisbon trip", areaID: free.id),
        "list-someday": .someday,
        "list-waiting": .waiting,
      ], asNext: true)
    if let errands = projects.first(where: { $0.reminderListID == "list-errands" }) {
      saveGoal(
        Goal(
          name: "Keep the house running", doneWhen: "No errand waits more than a week",
          areaID: personal.id, horizon: .thisYear,
          targetYear: Calendar.current.component(.year, from: AppClock.now)),
        serving: [errands.id])
    }
    // On the last working day before today, so today's is still due and the streak counts it
    // (a day off, such as the sample's 8 December holiday, pauses streaks).
    if let day = lastWorkingDay(before: AppClock.now),
      let trigger = settings.rituals.first(where: { $0.kind == .dailyPlanning })?
        .lastTrigger(before: day, calendar: .current)
    {
      perform {
        try store.logRitual(
          .dailyPlanning, trigger: trigger, outcome: .done, at: trigger.addingTimeInterval(10 * 60))
      }
    }
    capture("Buy stamps")
    capture("Ask Marta about the offsite agenda")
  }

  /// The latest day before `now`, at the same clock time, that is a work day without a day off.
  private func lastWorkingDay(before now: Date) -> Date? {
    let calendar = Calendar.current
    for back in 1...14 {
      guard let day = calendar.date(byAdding: .day, value: -back, to: now),
        settings.workDays.contains(calendar.component(.weekday, from: day)),
        let context = try? engineContext(now: day)
      else { continue }
      let off = context.events.contains {
        context.isDayOff($0) && $0.start <= day && day < $0.end
      }
      if !off { return day }
    }
    return nil
  }
}
