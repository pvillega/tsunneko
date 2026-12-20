import Foundation
import TaskPriorityCore

/// The fake data set as it looks after onboarding, for screenshots and snapshot tests: without it
/// a new data folder has no areas or list roles, so every screen shows its empty state.
extension AppModel {
  /// `TP_SETUP=sample` on fake data sets up a new data folder with `setUpSample()` at launch.
  static let setsUpSample =
    DataSource.current == .fake && ProcessInfo.processInfo.environment["TP_SETUP"] == "sample"

  /// Does what onboarding would on the sample lists and calendars, then adds a goal and two inbox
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
    capture("Buy stamps")
    capture("Ask Marta about the offsite agenda")
  }
}
