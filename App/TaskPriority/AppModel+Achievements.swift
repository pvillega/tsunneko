import Foundation
import TaskPriorityCore
import TaskPriorityGuide
import TaskPriorityStore

/// Achievements: the monitor earns badges from the event log after each commit, with the Stats
/// calendar (the Mac's first weekday and the Annual Review date). On by default. Turning them off
/// stops evaluating, hides the gallery and drops unsaid unlocks; earned badges and their dates
/// stay, and turning them back on finds what was earned meanwhile, in silence.
extension AppModel {
  /// The Stats calendar, read fresh for each evaluation from the saved settings.
  nonisolated static func achievementCalendar() -> StatsCalendar {
    statsConfig(AppSettings.load()).calendar
  }

  func startAchievements() {
    guard achievementMonitor == nil else { return }
    let monitor = AchievementMonitor(
      store: store, calendar: { AppModel.achievementCalendar() }, clock: { AppClock.now },
      onUnlock: { [weak self] _ in
        Task { @MainActor in self?.announceAchievements() }
      })
    achievementMonitor = monitor
    monitor.start()
    // Awards a relaunch found unsaid, such as after quitting before the guide queued them.
    announceAchievements()
  }

  func stopAchievements() {
    achievementMonitor?.stop()
    achievementMonitor = nil
    try? store.pauseAchievements()
    guideDropAchievements()
    revision += 1
  }

  /// Called from `settings`' didSet.
  func achievementSettingsChanged(from old: AppSettings) {
    if settings.achievements != old.achievements {
      if settings.achievements { startAchievements() } else { stopAchievements() }
    } else if settings.annualReview != old.annualReview {
      // Year in Review counts Stats years; earned tiers stay, progress is recounted.
      achievementMonitor?.refresh()
    }
  }

  /// Hands the guide what the ledger hasn't announced yet, as one burst, then marks every
  /// pending award announced, so each is considered once. With the guide off they unlock in
  /// silence; on Quiet the guide keeps them queued (its own rules).
  func announceAchievements() {
    guard settings.achievements,
      let pending = try? store.pendingAchievementAnnouncements(), !pending.isEmpty
    else {
      revision += 1
      return
    }
    let (spoken, earnedBy) = AchievementAward.announcement(pending)
    if !spoken.isEmpty {
      guideAchievementsUnlocked(
        spoken.map {
          GuideAchievement(
            id: $0.tierID, name: $0.badge?.title ?? $0.badgeID, adoration: $0.isTopTier)
        }, earnedBy: earnedBy)
    }
    try? store.markAchievementsAnnounced(pending)
    revision += 1
  }

  /// The gallery: every visible badge and each hidden one earned, in catalogue order.
  var achievementStatuses: [AchievementStatus] {
    _ = revision
    guard settings.achievements else { return [] }
    return (try? store.achievementStatuses(calendar: Self.achievementCalendar())) ?? []
  }
}
