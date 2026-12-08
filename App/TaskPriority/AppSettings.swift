import Foundation
import TaskPriorityCore
import TaskPriorityIntelligence

/// Plain preferences (section 2): work hours, ritual times, calendars for the exception, limits.
/// Stored in UserDefaults; everything about tasks and projects lives in SQLite.
struct AppSettings: Codable, Equatable {
  /// `Calendar` weekdays (1 = Sunday) that are work days.
  var workDays: Set<Int> = [2, 3, 4, 5, 6]
  var workStartMinute = 9 * 60
  var workEndMinute = 17 * 60 + 30
  /// Calendars that can take over the Now view (Q7); empty means all.
  var commitmentCalendarIDs: Set<String> = []
  var dailyPlanningMinute = 9 * 60
  var shutdownMinute = 17 * 60 + 30
  var weeklyReviewWeekday = 6
  var weeklyReviewMinute = 15 * 60
  var tasksPerProjectInToday = 3
  /// Codex model for estimates and the duplicate batch (R4-Q2).
  var estimateModel = CodexProvider.Model.solLow
  var limits = LimitSettingsCodable()
  /// Share of its area's hours a new project starts with, from onboarding or Settings. Optional so
  /// settings saved before it existed still decode.
  var newProjectSharePercent: Int?

  var newProjectShare: Double { Double(newProjectSharePercent ?? 10) / 100 }
  /// Whether the owner's lists with nothing open are flagged every 15 days. Optional so settings
  /// saved before it existed still decode; on unless turned off.
  var unusedListCheck: Bool?

  var checksUnusedLists: Bool {
    get { unusedListCheck ?? true }
    set { unusedListCheck = newValue }
  }

  /// `Calendar` weekdays (1 = Sunday) in the order this Mac shows a week.
  static var weekdaysInOrder: [Int] {
    let first = Calendar.current.firstWeekday
    return (0..<7).map { (first - 1 + $0) % 7 + 1 }
  }

  var workHours: [AvailabilityWindow] {
    [.weekly(weekdays: workDays, startMinute: workStartMinute, endMinute: workEndMinute)]
  }

  var rituals: [Ritual] {
    [
      .dailyPlanning(weekdays: workDays, minute: dailyPlanningMinute),
      .shutdown(weekdays: workDays, minute: shutdownMinute),
      .weeklyReview(weekday: weeklyReviewWeekday, minute: weeklyReviewMinute),
    ]
  }

  static let key = "settings.v1"

  static func load() -> AppSettings {
    guard let data = UserDefaults.app.data(forKey: key),
      let settings = try? JSONDecoder().decode(AppSettings.self, from: data)
    else { return AppSettings() }
    return settings
  }

  func save() {
    if let data = try? JSONEncoder().encode(self) {
      UserDefaults.app.set(data, forKey: Self.key)
    }
  }
}

/// Q16 defaults, Codable for preferences.
struct LimitSettingsCodable: Codable, Equatable {
  var missionsPerArea = 2
  var activeWorkProjects = 5
  var activePersonalProjects = 4
  var plannedCapacityFraction = 1.0
  var tasksInDailyPlan = 5

  var core: LimitSettings {
    var limits = LimitSettings()
    limits.missionsPerArea = missionsPerArea
    limits.activeWorkProjects = activeWorkProjects
    limits.activePersonalProjects = activePersonalProjects
    limits.plannedCapacityFraction = plannedCapacityFraction
    limits.tasksInDailyPlan = tasksInDailyPlan
    return limits
  }
}
