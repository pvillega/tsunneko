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

  /// At most three cards: done, then goals achieved (or neglected projects revisited), then a
  /// large change in the plan or Now picks, and a new miss at the bottom.
  func highlights(_ report: StatsReport) -> [Highlight] {
    var cards: [Highlight] = []
    if let done = report.value("tasks.done"), done > 0 {
      cards.append(Highlight(id: "done", metric: .count("tasks.done"), tint: .blue))
    }
    if let goals = report.value("goals.achieved"), goals > 0 {
      cards.append(Highlight(id: "goals", metric: .count("goals.achieved"), tint: .purple))
    } else if let back = report.value("projects.recovered"), back > 0 {
      cards.append(Highlight(id: "recovered", metric: .count("projects.recovered"), tint: .purple))
    }
    let miss = ["deadlines.missed", "appointments.missed"].first { id in
      (report.value(id) ?? 0) > 0 && (report.previousValue(id) ?? 0) == 0
    }
    if cards.count < (miss == nil ? 3 : 2) {
      let changes = [
        ("plan", "plan.kept", "plan.planned"), ("picks", "picks.finished", "picks.shown"),
      ].compactMap { id, part, whole -> (Highlight, Double)? in
        guard let now = Ratio(report, part, whole),
          let before = Ratio(previous: report, part, whole),
          now.whole >= 10, before.whole >= 10, abs(now.percent - before.percent) >= 10
        else { return nil }
        let up = now.percent > before.percent
        return (
          Highlight(id: id, metric: .ratio(part, whole), tint: up ? .teal : .orange),
          abs(now.percent - before.percent)
        )
      }
      if let change = changes.max(by: { $0.1 < $1.1 }) { cards.append(change.0) }
    }
    if let miss {
      cards.append(Highlight(id: miss, metric: .count(miss), tint: .orange))
    }
    return cards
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

/// Every measure for the period, next to the same point in the previous period.
struct StatsTable: View {
  let report: StatsReport
  let kind: StatPeriodKind

  var body: some View {
    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 0) {
      GridRow {
        Text("Measure").frame(maxWidth: .infinity, alignment: .leading)
        Text("This period").gridColumnAlignment(.trailing)
        Text("Before").gridColumnAlignment(.trailing)
      }
      .font(.caption).foregroundStyle(.secondaryText).padding(.vertical, 8)
      row("Done", count("tasks.done"))
      row("Delayed", delayed)
      row("Snoozes", count("tasks.snoozed"), part: true)
      row("Missed appointments", count("appointments.missed"), part: true)
      row("Missed deadlines", count("deadlines.missed"), part: true)
      row("Plan kept", ratio("plan.kept", "plan.planned"))
      row("Now picks finished", ratio("picks.finished", "picks.shown"))
      row("Goals achieved", count("goals.achieved"))
      row("Neglected projects revisited", count("projects.recovered"))
      row("Inbox at period end", count("inbox.size.end"))
      row("Median days to done", days("time.toDone.median"))
    }
    .padding(.horizontal, 14).padding(.bottom, 6)
    .group()
  }

  typealias Pair = (now: String, before: String)

  var none: String { String(localized: "No data") }

  func format(_ value: Double?) -> String { value.map { $0.formatted() } ?? none }

  func count(_ id: String) -> Pair { (format(report.value(id)), format(report.previousValue(id))) }

  func days(_ id: String) -> Pair {
    let text = { (value: Double?) in value.map { String(localized: "\($0.formatted()) d") } ?? none
    }
    return (text(report.value(id)), text(report.previousValue(id)))
  }

  var delayed: Pair {
    let ids = ["tasks.snoozed", "appointments.missed", "deadlines.missed"]
    let sum = { (values: [Double?]) -> String in
      let known = values.compactMap { $0 }
      return known.isEmpty ? none : known.reduce(0, +).formatted()
    }
    return (sum(ids.map(report.value)), sum(ids.map(report.previousValue)))
  }

  func ratio(_ part: String, _ whole: String) -> Pair {
    (
      Ratio(report, part, whole).map { "\(Int($0.percent))%" } ?? none,
      Ratio(previous: report, part, whole).map { "\(Int($0.percent))%" } ?? none
    )
  }

  @ViewBuilder func row(_ title: LocalizedStringKey, _ values: Pair, part: Bool = false)
    -> some View
  {
    Divider().gridCellUnsizedAxes(.horizontal).opacity(part ? 0 : 1)
    GridRow {
      Text(title).padding(.leading, part ? 14 : 0)
        .foregroundStyle(part ? AnyShapeStyle(.secondaryText) : AnyShapeStyle(.primary))
      Text(values.now).monospacedDigit()
      Text(values.before).monospacedDigit().foregroundStyle(.secondaryText)
    }
    .font(part ? .callout : .body)
    .padding(.vertical, part ? 3 : 8)
  }
}
