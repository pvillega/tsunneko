import SwiftUI
import TaskPriorityCore
import TaskPriorityStore

/// The Achievements tab of the main window: one growing coin per badge, grouped as in the
/// catalogue. A visible badge not earned yet shows its first coin greyed and locked; a hidden
/// one shows nothing at all until it is earned. Clicking a coin opens its details.
struct AchievementsPane: View {
  let model: AppModel
  @State private var selected: AchievementStatus?

  var body: some View {
    let statuses = model.achievementStatuses
    VStack(alignment: .leading, spacing: 18) {
      Text(
        "Badges for what you have done, with the date you earned each one. They never expire, and nothing here asks you to keep a streak."
      )
      .helperText().padding(.horizontal, 4)
      ForEach(AchievementGroup.allCases, id: \.self) { group in
        let badges = statuses.filter { $0.badge.group == group }
        if !badges.isEmpty {
          GroupHeader(title: group.title, systemImage: group.symbol, tint: group.accent)
            .padding(.top, 6)
          LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 14)],
            alignment: .leading, spacing: 14
          ) {
            ForEach(badges, id: \.badge.id) { status in
              Button {
                selected = status
              } label: {
                AchievementTile(status: status)
              }
              .buttonStyle(.plain)
            }
          }
        }
      }
    }
    .sheet(
      isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } })
    ) {
      if let selected { AchievementDetail(status: selected) }
    }
  }
}

/// One badge in the gallery: its coin, title and where it stands.
struct AchievementTile: View {
  let status: AchievementStatus

  var body: some View {
    VStack(spacing: 8) {
      BadgeCoin(status: status, size: 96)
      Text(LocalizedStringKey(status.badge.title))
        .font(.callout.weight(.semibold)).multilineTextAlignment(.center)
        .lineLimit(2, reservesSpace: true)
      Text(status.summary).font(.caption).foregroundStyle(.secondaryText)
        .multilineTextAlignment(.center).lineLimit(2, reservesSpace: true)
    }
    .frame(maxWidth: .infinity)
    .card(tint: status.earned.isEmpty ? .gray : status.badge.group.accent)
    .contentShape(Rectangle())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(LocalizedStringKey(status.badge.title)))
    .accessibilityValue(status.summary)
    .accessibilityAddTraits(.isButton)
  }
}

/// A badge's coin at its highest earned tier, or its first tier greyed with a lock.
struct BadgeCoin: View {
  let status: AchievementStatus
  var tier: Int?
  let size: CGFloat

  var body: some View {
    let earned =
      tier.map { t in status.earned.contains { $0.tier == t } }
      ?? !status.earned.isEmpty
    let shown = tier ?? status.earned.map(\.tier).max() ?? 1
    Image("badge-\(status.badge.id)-t\(shown)")
      .resizable().interpolation(.high).scaledToFit()
      .frame(width: size, height: size)
      .grayscale(earned ? 0 : 1).opacity(earned ? 1 : 0.4)
      .overlay(alignment: .bottomTrailing) {
        if !earned {
          Image(systemName: "lock.fill")
            .font(.system(size: size * 0.16, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(size * 0.06)
            .background(.background, in: Circle())
        }
      }
      .accessibilityHidden(true)
  }
}

/// A badge's details: what it is for, every tier with its date, and when counting began.
struct AchievementDetail: View {
  let status: AchievementStatus
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack(alignment: .center, spacing: 18) {
        BadgeCoin(status: status, size: 128)
        VStack(alignment: .leading, spacing: 6) {
          Text(LocalizedStringKey(status.badge.title)).font(.title.weight(.bold))
          Text(status.badge.group.title).font(.callout.weight(.medium))
            .foregroundStyle(.readable(status.badge.group.accent))
          Text(status.badge.story).fixedSize(horizontal: false, vertical: true)
          if let caption = status.badge.caption, !status.earned.isEmpty {
            Text(caption).italic().foregroundStyle(.secondaryText)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
      }
      VStack(spacing: 0) {
        ForEach(Array(status.badge.thresholds.enumerated()), id: \.offset) { index, threshold in
          if index > 0 { Divider().padding(.leading, 62) }
          tierRow(index + 1, threshold)
        }
      }
      .group()
      if let start = status.coverageStart, status.badge.coverage != .log {
        Text(
          "Counted from \(start.formatted(date: .abbreviated, time: .omitted)), when the app began recording what this badge needs."
        )
        .helperText()
      }
      HStack {
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }
    .padding(24)
    .frame(width: 520)
    .windowPage()
  }

  func tierRow(_ tier: Int, _ threshold: Int) -> some View {
    let award = status.earned.first { $0.tier == tier }
    return HStack(spacing: 12) {
      BadgeCoin(status: status, tier: tier, size: 40)
      VStack(alignment: .leading, spacing: 2) {
        Text(status.badge.milestone(threshold)).font(.body.weight(.medium))
        if let award {
          Text("Earned \(award.earnedDate)").font(.callout).foregroundStyle(.secondaryText)
        } else if tier == status.earned.count + 1 && status.count > 0 {
          Text("\(min(status.count, threshold)) of \(threshold) so far")
            .font(.callout).foregroundStyle(.secondaryText)
        } else {
          Text("Not yet").font(.callout).foregroundStyle(.secondaryText)
        }
      }
      Spacer()
      if award != nil {
        Image(systemName: "checkmark.seal.fill")
          .foregroundStyle(.readable(status.badge.group.accent))
          .accessibilityLabel("Earned")
      }
    }
    .padding(.horizontal, 12).padding(.vertical, 8)
    .accessibilityElement(children: .combine)
  }
}

extension AchievementAward {
  /// The local date it was earned on, with its own offset when recorded.
  var earnedDate: String {
    day(in: .current).start(in: .current).formatted(date: .abbreviated, time: .omitted)
  }
}

extension AchievementStatus {
  /// One line under the coin: the latest earned date, or how far to the next milestone.
  var summary: String {
    let tiers = badge.thresholds.count
    if let next, tiers > 1 {
      let reached = earned.count
      if reached > 0 { return String(localized: "Tier \(reached) of \(tiers) · next at \(next)") }
      if count > 0 { return String(localized: "\(count) of \(next)") }
    }
    if let last = earned.last {
      return tiers > 1
        ? String(localized: "All \(tiers) tiers · \(last.earnedDate)")
        : String(localized: "Earned \(last.earnedDate)")
    }
    return String(localized: "Not yet")
  }
}

extension AchievementGroup {
  var title: String {
    switch self {
    case .rituals: String(localized: "Rituals")
    case .tasks: String(localized: "Tasks")
    case .projects: String(localized: "Projects")
    case .goals: String(localized: "Goals")
    case .surprises: String(localized: "Surprises")
    case .cameos: String(localized: "Guest appearances")
    case .seasonal: String(localized: "Seasonal")
    }
  }

  var symbol: String {
    switch self {
    case .rituals: "sunrise"
    case .tasks: "checkmark.circle"
    case .projects: "folder"
    case .goals: "flag"
    case .surprises: "gift"
    case .cameos: "pawprint"
    case .seasonal: "leaf"
    }
  }

  /// The coins' accent colours (`design/badges/badges.json`).
  var accent: Color {
    switch self {
    case .rituals: Color(red: 1, green: 0.541, blue: 0.239)
    case .tasks: Color(red: 0.290, green: 0.659, blue: 1)
    case .projects: Color(red: 1, green: 0.494, blue: 0.714)
    case .goals: Color(red: 0.235, green: 0.769, blue: 0.541)
    case .surprises: Color(red: 0.910, green: 0.698, blue: 0.227)
    case .cameos: Color(red: 1, green: 0.788, blue: 0.235)
    case .seasonal: Color(red: 0.941, green: 0.314, blue: 0.431)
    }
  }
}

extension AchievementBadge {
  /// What earns it. Hidden badges show this only once earned.
  var story: LocalizedStringKey {
    switch id {
    case "first-light": "Days you finished Daily planning."
    case "lights-out": "Days you finished Shutdown."
    case "bookends": "Days you finished Daily planning and later Shutdown."
    case "sunday-best": "Weeks with a Weekly Review done, on any day of the week."
    case "year-in-review": "Years with an Annual Review done."
    case "full-house": "Finish each of the four rituals at least once, in any order."
    case "change-of-plan": "Use Swap to this project."
    case "second-wind": "Different tasks brought back from Someday / Maybe to Next."
    case "got-it": "Different tasks moved from Waiting For to Next."
    case "seeing-double": "Merge a duplicate task."
    case "getting-things-done":
      "Tasks you marked Done, each routine occurrence once. A Done you undo no longer counts, but a badge already earned stays."
    case "follow-through": "Finish a task you moved from Waiting For to Next."
    case "plot-twist": "Finish a task you brought back from Someday / Maybe to Next."
    case "inbox-zero": "Days when clarifying the last item emptied the inbox."
    case "back-in-orbit": "Work on a neglected project brings it back into its share."
    case "ship-it": "Different projects marked Done."
    case "north-star": "Save your first goal."
    case "dear-future-me": "Check in on a goal with a note."
    case "honest-paws": "Days with a goal check-in, whatever the rating."
    case "still-here": "Weeks you checked in on the same goal."
    case "closing-the-loop": "Finish a Weekly Review after a goal check-in the same day."
    case "graceful-exit": "Mark a goal Dropped."
    case "achieved": "Different goals marked Achieved."
    case "russian-dolls": "You merged a duplicate into a task that was itself a merged duplicate."
    case "time-capsule": "You brought a task back to Next a year after you put it away."
    case "passing-the-torch": "You checked in on a goal before and after an Annual Review."
    case "the-cat-came-back": "You finished a ritual you had skipped before."
    case "make-a-wish": "You checked in on a goal at 11:11."
    case "black-cat": "You finished a ritual on Friday the 13th."
    case "leap-cat": "You finished a ritual on 29 February."
    case "rascals-keep-pile":
      "You merged a duplicate into a task you had brought back from Someday."
    case "kitsus-plan-b": "You swapped to a project after Daily planning the same day."
    case "kames-long-swim": "You checked in on a goal a year after its first check-in."
    case "yorus-night-shift": "You finished Shutdown after a Weekly Review the same day."
    case "hexs-necromancy": "You brought a Someday task back to Next in the last week of October."
    case "noels-out-of-office": "You finished Shutdown between 18 and 24 December."
    case "kiras-small-print": "You saved a new goal in the first week of January."
    case "kokoros-secret-admirer":
      "You checked in on a goal with a note between 8 and 14 February."
    default: ""
    }
  }

  /// The written caption on a guest's or a seasonal coin.
  var caption: LocalizedStringKey? {
    switch id {
    case "rascals-keep-pile": "“I went through the whole pile. We’re keeping this one.”"
    case "kitsus-plan-b": "“I liked your plan. I liked your second one more.”"
    case "kames-long-swim": "“You can stop looking for the finish line. Look how far we swam.”"
    case "yorus-night-shift": "“I’ll keep watch. You’re off duty.”"
    case "hexs-necromancy": "“It lives. Please tell me you remember why.”"
    case "noels-out-of-office": "“I wrapped it. Don’t you dare open it again today.”"
    case "kiras-small-print": "“One little spark. Fine. Let’s see where it goes.”"
    case "kokoros-secret-admirer": "“A note for future you? …I’ll make sure it gets there.”"
    default: nil
    }
  }

  /// A milestone in the badge's own unit, such as "10 days".
  func milestone(_ n: Int) -> LocalizedStringKey {
    guard thresholds.count > 1 || n > 1 else { return "Once" }
    switch id {
    case "first-light", "lights-out", "bookends", "inbox-zero", "honest-paws":
      return "^[\(n) day](inflect: true)"
    case "sunday-best", "still-here": return "^[\(n) week](inflect: true)"
    case "year-in-review": return "^[\(n) year](inflect: true)"
    case "ship-it": return "^[\(n) project](inflect: true)"
    case "achieved": return "^[\(n) goal](inflect: true)"
    default: return "^[\(n) task](inflect: true)"
    }
  }
}
