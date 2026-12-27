import SwiftUI
import TaskPriorityCore
import XCTest

@testable import TaskPriority

/// Snapshots of the window pages on the fake data at a fixed time, light and dark. Baselines are
/// in `__Snapshots__/WindowSnapshotTests/`; AGENTS.md, under Screen snapshots, says how they are
/// recorded.
@MainActor final class WindowSnapshotTests: XCTestCase {
  var model: AppModel { Fixture.model }

  // Split views don't draw correctly outside a real window (black selection, blank detail), so
  // the main window and Help are snapshotted without their sidebars: the page each tab shows.
  func mainPage(_ content: some View) -> some View {
    MainWindow(model: model).page { content }
      .frame(maxWidth: .infinity, maxHeight: .infinity).windowPage()
  }

  static let pageSize = CGSize(width: 800, height: 680)
  static let settingsSize = CGSize(width: 760, height: 560)
  static let ritualSize = CGSize(width: 760, height: 720)

  func testMainGoals() { assertWindow(mainPage(GoalsPane(model: model)), size: Self.pageSize) }
  func testMainBoard() {
    assertWindow(BoardView(model: model).windowPage(), size: Self.pageSize)
  }
  func testMainSomeday() {
    assertWindow(mainPage(SomedayLists(model: model)), size: Self.pageSize)
  }
  func testMainRituals() {
    assertWindow(mainPage(RitualsList(model: model)), size: Self.pageSize)
  }
  func testMainStats() { assertWindow(mainPage(StatsPane(model: model)), size: Self.pageSize) }

  /// The gallery once the sample's history is evaluated, so earned badges are in.
  func testMainAchievements() {
    model.achievementMonitor?.waitUntilIdle()
    model.announceAchievements()
    assertWindow(mainPage(AchievementsPane(model: model)), size: Self.pageSize)
  }

  /// A tiered badge's details: each milestone, earned or still ahead. The sample's Daily planning
  /// on the last working day before `Fixture.now` earns First Light's first tier, so its date is
  /// fixed too.
  func testAchievementDetail() {
    model.achievementMonitor?.waitUntilIdle()
    let status = model.achievementStatuses.first { $0.badge.id == "first-light" }!
    assertWindow(AchievementDetail(status: status), size: CGSize(width: 520, height: 780))
  }

  // Each Settings tab's page, without the window's tab bar.
  func testSettingsGeneral() {
    assertWindow(GeneralSettings(model: model), size: Self.settingsSize)
  }
  func testSettingsAreas() { assertWindow(AreasSettings(model: model), size: Self.settingsSize) }
  func testSettingsLists() { assertWindow(ListsSettings(model: model), size: Self.settingsSize) }
  func testSettingsLimits() { assertWindow(LimitsSettings(model: model), size: Self.settingsSize) }
  func testSettingsGuide() { assertWindow(GuideSettingsTab(model: model), size: Self.settingsSize) }
  func testSettingsSnapshots() {
    assertWindow(SnapshotSettings(model: model), size: Self.settingsSize)
  }
  func testSettingsData() { assertWindow(DataSettings(model: model), size: Self.settingsSize) }

  func ritual(_ kind: Ritual.Kind) -> some View {
    model.activeRitual = kind
    return RitualWindow(model: model)
  }

  func testRitualDailyPlanning() { assertWindow(ritual(.dailyPlanning), size: Self.ritualSize) }
  func testRitualShutdown() { assertWindow(ritual(.shutdown), size: Self.ritualSize) }
  func testRitualWeeklyReview() { assertWindow(ritual(.weeklyReview), size: Self.ritualSize) }
  func testRitualAnnualReview() { assertWindow(ritual(.annualReview), size: Self.ritualSize) }

  func testHelpTutorial() {
    assertWindow(HelpTopicView(topic: HelpTopic.topic(.tutorial)), size: Self.pageSize)
  }

  /// Onboarding reopened after setup starts at its overview.
  func testOnboardingOverview() {
    assertWindow(OnboardingView(model: model), size: Self.settingsSize)
  }

  func onboarding(_ step: OnboardingView.Step) -> some View {
    OnboardingView(model: model, start: step)
  }

  func testOnboardingAreas() { assertWindow(onboarding(.areas), size: Self.settingsSize) }
  func testOnboardingGoals() { assertWindow(onboarding(.goals), size: Self.settingsSize) }
  func testOnboardingLists() { assertWindow(onboarding(.lists), size: Self.settingsSize) }
  func testOnboardingLinks() { assertWindow(onboarding(.links), size: Self.settingsSize) }
  func testOnboardingCalendar() { assertWindow(onboarding(.calendar), size: Self.settingsSize) }
  func testOnboardingApply() { assertWindow(onboarding(.apply), size: Self.settingsSize) }
}
