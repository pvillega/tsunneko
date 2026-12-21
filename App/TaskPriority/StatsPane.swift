import SwiftUI
import TaskPriorityCore
import TaskPriorityStore

/// The Stats tab of the main window: Highlights (accomplishments first, then things to watch),
/// then every measure for the period next to the same point in the previous one.
struct StatsPane: View {
  let model: AppModel
  @AppStorage("stats.period", store: .app) private var kind = StatPeriodKind.week
  @State private var offset = 0

  var body: some View {
    let report = model.statsReport(kind, offset: offset, at: model.clock)
    VStack(alignment: .leading, spacing: 18) {
      HStack(spacing: 10) {
        Picker("Period", selection: $kind) {
          Text("Week").tag(StatPeriodKind.week)
          Text("Month").tag(StatPeriodKind.month)
          Text("Year").tag(StatPeriodKind.year)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .onChange(of: kind) { offset = 0 }
        Spacer()
        Button("Previous period", systemImage: "chevron.left") { offset -= 1 }
          .labelStyle(.iconOnly)
          .disabled(atDataStart(report))
        Text(report.map { title($0.period) } ?? "").font(.headline).frame(minWidth: 150)
        Button("Next period", systemImage: "chevron.right") { offset += 1 }
          .labelStyle(.iconOnly).disabled(offset >= 0)
      }
      .capsuleButton()
      if let report {
        GroupHeader(title: "Highlights", systemImage: "sparkles")
        Text(context(report)).helperText().padding(.horizontal, 4)
        let cards = highlights(report)
        if cards.isEmpty {
          Text("No milestones or large changes so far.").helperText().padding(.horizontal, 4)
        }
        ForEach(cards) { HighlightCard(card: $0, report: report, kind: kind) }
        // As the CSV and MCP report them: at the end of the period, or today while it runs.
        let through = report.current.upperBound
        let streaks = model.streaks(at: model.clock).filter { $0.standing(through: through) != nil }
        if !streaks.isEmpty {
          GroupHeader(
            title: report.finished
              ? String(
                localized:
                  "Streaks as of \(through.start(in: .current).formatted(date: .abbreviated, time: .omitted))"
              )
              : String(localized: "Streaks as of today"),
            systemImage: "flame"
          ).padding(.top, 8)
          if let start = streaks.first?.dataStart {
            Text(
              "Data since \(start.start(in: .current).formatted(date: .abbreviated, time: .omitted))"
            )
            .helperText().padding(.horizontal, 4)
          }
          StreaksTable(streaks: streaks, through: through)
        }
        if !report.goalCheckIns.isEmpty {
          GoalCheckInStrips(strips: report.goalCheckIns)
        }
        GroupHeader(title: "All stats", systemImage: "list.bullet").padding(.top, 8)
        StatsTable(report: report, kind: kind)
        Text("Delayed counts events: a task can be snoozed more than once.")
          .helperText().padding(.horizontal, 4)
      } else {
        Text("No stats yet.").helperText()
      }
    }
  }

  /// No going back past the period where data starts.
  func atDataStart(_ report: StatsReport?) -> Bool {
    guard let report, let start = report.dataStart else { return true }
    return report.period.start <= start
  }

  func title(_ period: StatPeriod) -> String {
    let start = period.start.start(in: .current)
    let end = period.end.start(in: .current)
    switch period.kind {
    case .week: return "Week of \(start.formatted(.dateTime.day().month()))"
    case .month: return start.formatted(.dateTime.month(.wide).year())
    case .year:
      return
        "\(start.formatted(.dateTime.day().month().year())) – \(end.formatted(.dateTime.day().month().year()))"
    case .day: return start.formatted(date: .abbreviated, time: .omitted)
    }
  }

  func context(_ report: StatsReport) -> String {
    let range = { (days: ClosedRange<LocalDay>) in
      let from = days.lowerBound.start(in: .current)
      let to = days.upperBound.start(in: .current)
      return
        "\(from.formatted(.dateTime.day().month())) – \(to.formatted(.dateTime.day().month().year()))"
    }
    let current = range(report.current)
    guard report.previousValue("tasks.done") != nil else {
      return report.finished
        ? String(localized: "\(current). No data for the period before.")
        : String(localized: "So far: \(current). No data for the period before.")
    }
    let previous = range(report.previous)
    return report.finished
      ? String(localized: "\(current) compared with \(previous).")
      : String(localized: "So far: \(current) compared with \(previous).")
  }

  func highlights(_ report: StatsReport) -> [Highlight] {
    report.highlights.map { card in
      switch card {
      case .done: Highlight(id: "done", metric: .count("tasks.done"), tint: .blue)
      case .goalsAchieved: Highlight(id: "goals", metric: .count("goals.achieved"), tint: .purple)
      case .projectsRecovered:
        Highlight(id: "recovered", metric: .count("projects.recovered"), tint: .purple)
      case .planKept, .picksFinished:
        highlight(card, report)
      case .deadlinesMissed:
        Highlight(id: "deadlines.missed", metric: .count("deadlines.missed"), tint: .orange)
      case .appointmentsMissed:
        Highlight(id: "appointments.missed", metric: .count("appointments.missed"), tint: .orange)
      }
    }
  }

  /// Teal when the share went up, orange when it went down.
  func highlight(_ card: StatHighlight, _ report: StatsReport) -> Highlight {
    let (id, part, whole) =
      card == .planKept ? ("plan", "plan.kept", "plan.planned") : ("picks", "picks.finished", "picks.shown")
    let up = (report.percent(part, whole) ?? 0) >= (report.percent(part, whole, previous: true) ?? 0)
    return Highlight(id: id, metric: .ratio(part, whole), tint: up ? .teal : .orange)
  }
}

struct Highlight: Identifiable {
  enum Metric {
    case count(String)
    case ratio(String, String)
  }
  let id: String
  let metric: Metric
  let tint: Color
}

/// A share such as \"plan kept\": its two parts, divided only for display.
struct Ratio {
  let part: Double
  let whole: Double
  var percent: Double { whole > 0 ? (part / whole * 100).rounded() : 0 }

  init?(_ report: StatsReport, _ part: String, _ whole: String) {
    guard let p = report.value(part), let w = report.value(whole), w > 0 else { return nil }
    self.part = p
    self.whole = w
  }

  init?(previous report: StatsReport, _ part: String, _ whole: String) {
    guard let p = report.previousValue(part), let w = report.previousValue(whole), w > 0 else {
      return nil
    }
    self.part = p
    self.whole = w
  }
}

struct HighlightCard: View {
  let card: Highlight
  let report: StatsReport
  let kind: StatPeriodKind

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        SymbolTile(systemName: symbol, color: card.tint, size: 24)
        Text(title).font(.callout.weight(.semibold)).foregroundStyle(.secondaryText)
        if case .count(let id) = card.metric, let start = report.dataStart(for: [id]),
          start > report.period.start
        {
          Spacer()
          Text(
            "Data since \(start.start(in: .current).formatted(date: .abbreviated, time: .omitted))"
          )
          .font(.caption).foregroundStyle(.secondaryText)
        }
      }
      Text(story).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
      if let bars { bars }
    }
    .card(tint: card.tint)
  }

  var symbol: String {
    switch card.id {
    case "done": "checkmark.circle"
    case "goals": "flag.fill"
    case "recovered": "arrow.uturn.backward"
    case "plan": "list.number"
    case "picks": "arrow.right"
    default: "clock.badge.exclamationmark"
    }
  }

  var title: LocalizedStringKey {
    switch card.id {
    case "done": "Done"
    case "goals": "Goals achieved"
    case "recovered": "Neglected projects"
    case "plan": "Daily plan"
    case "picks": "Now picks"
    case "deadlines.missed": "Missed deadlines"
    default: "Missed appointments"
    }
  }

  /// Plural forms follow the count through automatic grammar agreement (`inflect`).
  var story: LocalizedStringKey {
    switch card.metric {
    case .count(let id):
      let n = Int(report.value(id) ?? 0)
      switch card.id {
      case "done": return "You finished ^[\(n) task](inflect: true)."
      case "goals":
        let before = Int(report.previousValue(id) ?? 0)
        return n > before && report.previousValue(id) != nil
          ? "You achieved ^[\(n) goal](inflect: true), \(n - before) more than before."
          : "You achieved ^[\(n) goal](inflect: true)."
      case "recovered": return "You returned to ^[\(n) neglected project](inflect: true)."
      case "deadlines.missed": return "You missed ^[\(n) deadline](inflect: true)."
      default: return "You missed ^[\(n) appointment](inflect: true)."
      }
    case .ratio(let part, let whole):
      let now = Int(Ratio(report, part, whole)?.percent ?? 0)
      let before = Int(Ratio(previous: report, part, whole)?.percent ?? 0)
      switch (card.id == "plan", now >= before) {
      case (true, true):
        return "You finished \(now)% of tasks on their planned day, up from \(before)%."
      case (true, false):
        return "You finished \(now)% of tasks on their planned day, down from \(before)%."
      case (false, true):
        return "You finished \(now)% of the tasks Now suggested, up from \(before)%."
      case (false, false):
        return "You finished \(now)% of the tasks Now suggested, down from \(before)%."
      }
    }
  }

  /// This period in colour and the previous one in grey, on one scale.
  var bars: AnyView? {
    let rows: [(LocalizedStringKey, Double?, String)]
    let scale: Double
    switch card.metric {
    case .count(let id):
      guard let before = report.previousValue(id) else { return nil }
      let now = report.value(id) ?? 0
      rows = [("This period", now, now.formatted()), ("Before", before, before.formatted())]
      scale = max(now, before, 1)
    case .ratio(let part, let whole):
      let now = Ratio(report, part, whole)
      let before = Ratio(previous: report, part, whole)
      rows = [
        ("This period", now?.percent, now.map { "\(Int($0.part)) of \(Int($0.whole))" } ?? ""),
        ("Before", before?.percent, before.map { "\(Int($0.part)) of \(Int($0.whole))" } ?? ""),
      ]
      scale = 100
    }
    return AnyView(
      Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
        ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
          GridRow {
            Text(row.0).font(.caption).foregroundStyle(.secondaryText)
            GeometryReader { geometry in
              Capsule().fill(.primary.opacity(0.08))
                .overlay(alignment: .leading) {
                  Capsule().fill(index == 0 ? card.tint : .gray.opacity(0.6))
                    .frame(width: geometry.size.width * min(1, (row.1 ?? 0) / scale))
                }
            }
            .frame(height: 10)
            Text(row.1.map { scale == 100 ? "\(Int($0))%" : $0.formatted() } ?? "")
              .font(.number(15)).gridColumnAlignment(.trailing)
            Text(row.2 == row.1?.formatted() ? "" : row.2).font(.caption)
              .foregroundStyle(.secondaryText)
          }
        }
      })
  }
}

/// Every measure for the period, next to the same point in the previous period: the same
/// numbers the CSV and the MCP stats tool give, grouped as the Highlights are.
struct StatsTable: View {
  let report: StatsReport
  let kind: StatPeriodKind

  var body: some View {
    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 0) {
      GridRow {
        Text("Measure").frame(maxWidth: .infinity, alignment: .leading)
        Text("This period").gridColumnAlignment(.trailing)
        Text("Before").gridColumnAlignment(.trailing)
        Text("Data since").gridColumnAlignment(.trailing)
      }
      .font(.caption).foregroundStyle(.secondaryText).padding(.vertical, 8)
      section("Tasks")
      row("Done", count("tasks.done"))
      row("Dropped", count("tasks.dropped"))
      row("Merged as duplicates", count("tasks.merged"), part: true)
      row("Captured", count("tasks.captured"))
      row("Clarified", count("tasks.clarified"))
      row("Median days to done", days("time.toDone.median"))
      row("Median days in the inbox", days("time.doneInInbox.median"), part: true)
      row("Median days as a next action", days("time.asNext.median"), part: true)
      section("Delays")
      row("Delayed", delayed)
      row("Snoozes", count("tasks.snoozed"), part: true)
      row("Missed appointments", count("appointments.missed"), part: true)
      row("Missed deadlines", count("deadlines.missed"), part: true)
      section("Plans and picks")
      row("Daily plan kept", ratio("plan.kept", "plan.planned"))
      row("Done outside daily plans", count("plan.unplanned"))
      row("Weekly plan kept", ratio("weeklyPlan.kept", "weeklyPlan.planned"))
      row("Done outside weekly plans", count("weeklyPlan.unplanned"))
      row("Now picks finished", ratio("picks.finished", "picks.shown"))
      pickRows
      section("Neglected projects")
      row("Projects left behind", count("projects.starved"))
      row("Neglected projects revisited", count("projects.recovered"))
      row("Swaps", count("projects.swapped"))
      row("Total time neglected", minutes("projects.neglectedMinutes"))
      row("Average time to recover", minutes("projects.recoveryMinutes.mean"))
      section("Inbox")
      row("Median days to clarify", days("time.inInbox.median"))
      row("Inbox at period end", count("inbox.size.end"))
      row("Days the inbox was empty", count("inbox.zeroDays"))
      section("Goals")
      row("Goals achieved", count("goals.achieved"))
      row("Goals dropped", count("goals.dropped"))
      row("Check-ins: On track", count("goals.checkIns.onTrack"))
      row("Check-ins: Slow", count("goals.checkIns.slow"))
      row("Check-ins: Stuck", count("goals.checkIns.stuck"))
      section("Rituals")
      ForEach(AppModel.ritualKinds, id: \.self) { kind in
        row(LocalizedStringKey(AppModel.ritualTitles[kind]!), count("rituals.\(kind.rawValue).done"))
        row("Skipped", count("rituals.\(kind.rawValue).skipped"), part: true)
        row("Expired", count("rituals.\(kind.rawValue).expired"), part: true)
      }
      section("Estimates")
      row("Estimate coverage", percent("estimates.coverage"))
      row("Done without an estimate", count("estimates.missing"), part: true)
      row("Done in Reminders, estimate unknown", count("estimates.unknown"), part: true)
      row("Average estimate range", minutes("estimates.width.mean"))
      // Answers only when the question is on, or when either period has some.
      ForEach(EstimateBand.allCases.filter(showsAnswers), id: \.self) { band in
        let prefix = "estimates.\(band.rawValue)"
        row(bandTitle(band), count("\(prefix).answered"))
        row("Shorter", percent("\(prefix).shorter"), part: true)
        row("About right", percent("\(prefix).aboutRight"), part: true)
        row("Longer", percent("\(prefix).longer"), part: true)
      }
      section("Calendar")
      row("Commitments", count("calendar.commitments"))
      row("Time in commitments", hours("calendar.commitmentMinutes"))
      row("Travel time", minutes("calendar.travelMinutes"))
      row("Days off", count("calendar.daysOff"))
      row("Appointments done on the scheduled day", count("appointments.doneOnDay"))
      row("Events marked done", count("calendar.marked.done"))
      row("Events skipped", count("calendar.marked.skipped"))
      row("Events left unmarked", count("calendar.unmarked"))
      breakdown(.area, "By area")
      breakdown(.project, "By project")
      breakdown(.goal, "By goal")
    }
    .padding(.horizontal, 14).padding(.bottom, 6)
    .group()
  }

  @ViewBuilder func breakdown(_ kind: StatGroupKind, _ title: LocalizedStringKey) -> some View {
    let groups = report.groups.filter { $0.kind == kind }
    if !groups.isEmpty {
      section(title)
      ForEach(groups, id: \.id) { group in
        let name = group.name ?? group.id.uuidString
        Divider().gridCellUnsizedAxes(.horizontal)
        GridRow { Text(name).gridCellColumns(4).padding(.vertical, 8) }
        row("Done", pair(group, "tasks.done"), part: true)
        row("Dropped", pair(group, "tasks.dropped"), part: true)
        if kind == .project {
          row("Times left behind", pair(group, "projects.starved"), part: true)
          row("Times revisited", pair(group, "projects.recovered"), part: true)
          row("Swaps", pair(group, "projects.swapped"), part: true)
          row("Total time neglected", pair(group, "projects.neglectedMinutes"), part: true)
          row("Average time to recover", pair(group, "projects.recoveryMinutes.mean"), part: true)
        }
      }
    }
  }

  func pair(_ group: StatsReport.Group, _ id: String) -> Values {
    let text = StatMetric.named(id)?.unit == .minutes ? minuteText : format
    return (text(group.values[id]), text(group.previousValues[id]), report.dataStart(for: [id]))
  }

  typealias Values = (now: String, before: String, start: LocalDay?)

  func values(_ id: String, format: (Double?) -> String) -> Values {
    (format(report.value(id)), format(report.previousValue(id)), report.dataStart(for: [id]))
  }

  @AppStorage(AppModel.estimateTapKey, store: .app) private var estimateTap = false

  func showsAnswers(_ band: EstimateBand) -> Bool {
    let id = "estimates.\(band.rawValue).answered"
    return estimateTap || (report.value(id) ?? 0) > 0 || (report.previousValue(id) ?? 0) > 0
  }

  func bandTitle(_ band: EstimateBand) -> LocalizedStringKey {
    switch band {
    case .upTo15: "Answers for tasks up to 15 min"
    case .from16To60: "Answers for tasks of 16 to 60 min"
    case .over60: "Answers for tasks over an hour"
    }
  }

  /// A stored percentage, such as coverage, rounded to a whole number.
  func percent(_ id: String) -> Values {
    let text = { (value: Double?) in value.map { "\(Int($0.rounded()))%" } ?? none }
    return values(id, format: text)
  }

  func minuteText(_ value: Double?) -> String {
    value.map { String(localized: "\(Int($0.rounded())) min") } ?? none
  }

  func minutes(_ id: String) -> Values {
    values(id, format: minuteText)
  }

  var none: String { String(localized: "No data") }

  func format(_ value: Double?) -> String { value.map { $0.formatted() } ?? none }

  func count(_ id: String) -> Values { values(id, format: format) }

  func days(_ id: String) -> Values {
    let text = { (value: Double?) in value.map { String(localized: "\($0.formatted()) d") } ?? none
    }
    return values(id, format: text)
  }

  /// Calendar minutes as hours, such as \"12.5 h\".
  func hours(_ id: String) -> Values {
    let text = { (value: Double?) in
      value.map {
        String(localized: "\(($0 / 60).formatted(.number.precision(.fractionLength(0...1)))) h")
      }
        ?? none
    }
    return values(id, format: text)
  }

  /// Only when every part has data; see `StatsReport.delayed`.
  var delayed: Values {
    (
      format(report.delayed), format(report.previousDelayed),
      report.dataStart(for: StatsReport.delayedParts)
    )
  }

  func ratio(_ part: String, _ whole: String) -> Values {
    (
      Ratio(report, part, whole).map { "\(Int($0.percent))%" } ?? none,
      Ratio(previous: report, part, whole).map { "\(Int($0.percent))%" } ?? none,
      report.dataStart(for: [part, whole])
    )
  }

  @ViewBuilder func section(_ title: LocalizedStringKey) -> some View {
    GridRow {
      Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondaryText)
        .gridCellColumns(4)
    }
    .padding(.top, 14).padding(.bottom, 2)
  }

  @ViewBuilder func row(_ title: LocalizedStringKey, _ values: Values, part: Bool = false)
    -> some View
  {
    Divider().gridCellUnsizedAxes(.horizontal).opacity(part ? 0 : 1)
    GridRow {
      Text(title).padding(.leading, part ? 14 : 0)
        .foregroundStyle(part ? AnyShapeStyle(.secondaryText) : AnyShapeStyle(.primary))
      Text(values.now).monospacedDigit()
      Text(values.before).monospacedDigit().foregroundStyle(.secondaryText)
      Text(values.start?.start(in: .current).formatted(date: .abbreviated, time: .omitted) ?? none)
        .font(.callout).monospacedDigit().foregroundStyle(.secondaryText)
        .fontWeight(values.start.map { $0 > report.period.start } == true ? .semibold : .regular)
    }
    .font(part ? .callout : .body)
    .padding(.vertical, part ? 3 : 8)
  }
}

/// Each habit's run and best run at the end of `through`, with the two weeks (or eight weeks for
/// the Weekly Review) up to then as dots. A missed day ends a run but is never called a lost
/// streak.
struct StreaksTable: View {
  let streaks: [Streak]
  let through: LocalDay

  var body: some View {
    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 0) {
      GridRow {
        Text("Habit").frame(maxWidth: .infinity, alignment: .leading)
        Text("Recent").gridColumnAlignment(.leading)
        Text("This run").gridColumnAlignment(.trailing)
        Text("Best run").gridColumnAlignment(.trailing)
      }
      .font(.caption).foregroundStyle(.secondaryText).padding(.vertical, 8)
      ForEach(streaks, id: \.kind) { streak in
        let standing = streak.standing(through: through) ?? (0, 0)
        Divider().gridCellUnsizedAxes(.horizontal)
        GridRow {
          Text(title(streak.kind))
          HStack(spacing: 3) {
            let recent = streak.marks(through: through).suffix(streak.kind == .weeklyReview ? 8 : 14)
            ForEach(Array(recent.enumerated()), id: \.offset) {
              dot($0.element.mark)
            }
          }
          Text(count(standing.current, streak.kind)).monospacedDigit()
          Text(count(standing.best, streak.kind)).monospacedDigit().foregroundStyle(.secondaryText)
        }
        .padding(.vertical, 8)
      }
    }
    .padding(.horizontal, 14).padding(.bottom, 6)
    .group()
  }

  func title(_ kind: StreakKind) -> LocalizedStringKey {
    switch kind {
    case .dailyPlanning: "Daily planning"
    case .shutdown: "Shutdown"
    case .taskDone: "A task done"
    case .weeklyReview: "Weekly Review"
    }
  }

  func count(_ n: Int, _ kind: StreakKind) -> LocalizedStringKey {
    kind == .weeklyReview ? "^[\(n) week](inflect: true)" : "^[\(n) day](inflect: true)"
  }

  /// Kept is filled, safety net and healed are outlined, paused is faint, missed is empty.
  func dot(_ mark: Streak.Mark) -> some View {
    let (fill, stroke, help): (Color, Color, LocalizedStringKey) =
      switch mark {
      case .kept: (.accentColor, .accentColor, "Kept")
      case .safetyNet: (.clear, .accentColor, "Safety net")
      case .healed: (.accentColor.opacity(0.4), .accentColor, "Healed")
      case .paused: (.gray.opacity(0.25), .clear, "Paused")
      case .missed: (.clear, .gray.opacity(0.5), "Missed")
      case .pending: (.clear, .gray.opacity(0.25), "Today")
      }
    return Circle().fill(fill).overlay(Circle().strokeBorder(stroke, lineWidth: 1.5))
      .frame(width: 9, height: 9).help(help)
  }
}
