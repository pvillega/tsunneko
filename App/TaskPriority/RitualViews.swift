import SwiftUI
import TaskPriorityCore
import TaskPriorityStore

/// Banners at the top of the menu for rituals that are due (C12). Skippable; they expire by themselves.
struct RitualBanners: View {
  let model: AppModel
  @Environment(\.openWindow) private var openWindow
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    TimelineView(.everyMinute) { timeline in
      VStack(spacing: 6) {
        ForEach(model.dueRituals(at: timeline.date)) { due in
          HStack(spacing: 10) {
            SymbolTile(systemName: due.ritual.kind.symbol, color: .blue)
            Text("\(AppModel.ritualTitles[due.ritual.kind]!) is due").font(.callout)
            Spacer()
            Button("Start") {
              model.startRitual(due.ritual.kind)
              NSApplication.shared.activate()
              openWindow(id: "ritual")
              dismiss()
            }
            .capsuleButton(prominent: true)
            .controlSize(.small)
            Button("Skip") { model.finishRitual(due.ritual.kind, outcome: .skipped) }
              .capsuleButton()
              .controlSize(.small)
          }
          .buttonBorderShape(.capsule)
          .padding(10)
          .group()
        }
      }
    }
  }
}

/// Final Version Perfected (C15): one question at a time, the answers become the plan order.
/// With `freeMinutes`, a budget bar shows the ordered tasks' likely time against it.
struct FVPChooser: View {
  let model: AppModel
  let items: [TaskRecord]
  var freeMinutes: Int? = nil
  let done: ([UUID]) -> Void
  @State private var session: FVPSession<UUID>?

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let question = session?.question {
        Text("Do you want to do this more than the marked one?").font(.headline)
        HStack(spacing: 10) {
          Image(systemName: "bookmark.fill").foregroundStyle(.orange)
          Text("Marked").foregroundStyle(.secondary)
          Text(title(question.benchmark)).fontWeight(.semibold).lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .group()
        VStack(alignment: .leading, spacing: 8) {
          Text(title(question.candidate)).font(.title3.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
          chips(question.candidate)
        }
        .card(tint: .green)
        HStack {
          Spacer()
          Button("No") { session?.answer(preferCandidate: false) }
            .buttonStyle(.bordered)
            .keyboardShortcut("n", modifiers: [])
          Button {
            session?.answer(preferCandidate: true)
          } label: {
            Label("Yes, more", systemImage: "checkmark")
          }
          .buttonStyle(.borderedProminent)
          .keyboardShortcut("y", modifiers: [])
        }
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        budget(ordered: session?.ordered ?? [])
      } else if let session {
        Text("Order").font(.headline)
        VStack(spacing: 0) {
          ForEach(Array(session.ordered.enumerated()), id: \.offset) { index, id in
            if index > 0 { Divider().padding(.leading, 36) }
            PlanRow(number: index + 1, title: title(id), minutes: record(id)?.estimateLikely)
              .padding(.horizontal, 10).frame(minHeight: 32)
          }
        }
        .group()
        budget(ordered: session.ordered)
        Button("Use this order") { done(session.ordered) }
          .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
      }
    }
    .onAppear { session = FVPSession(items: items.map(\.id)) }
  }

  @ViewBuilder func chips(_ id: UUID) -> some View {
    let record = record(id)
    HStack(spacing: 6) {
      if let project = model.projects.first(where: { $0.id == record?.projectId }) {
        let kind = model.areas.first { $0.id == project.project.areaID }?.area.kind ?? .personal
        Chip(text: project.name, systemImage: kind.symbol, tint: kind.tint)
      }
      if let min = record?.estimateMin, let max = record?.estimateMax {
        Chip(text: "\(min)–\(max) min", systemImage: "clock", tint: .secondary)
      }
    }
  }

  /// The ordered tasks so far as segments of a capsule, against the free time today.
  @ViewBuilder func budget(ordered: [UUID]) -> some View {
    let minutes = ordered.compactMap { record($0)?.estimateLikely }
    let total = minutes.reduce(0, +)
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline) {
        Text("Order · \(ordered.count) of \(items.count)")
          .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        Spacer()
        Text(compactDuration(total)).font(.number(15))
        if let freeMinutes {
          Text("of \(compactDuration(freeMinutes))").font(.number(12, weight: .semibold))
            .foregroundStyle(.secondary)
        }
      }
      if let freeMinutes, freeMinutes > 0 {
        GeometryReader { geo in
          HStack(spacing: 3) {
            ForEach(Array(minutes.enumerated()), id: \.offset) { index, value in
              Capsule().fill(total > freeMinutes ? Color.orange : .accentColor)
                .opacity(1 - Double(index % 2) * 0.25)
                .frame(
                  width: max(4, geo.size.width * Double(value) / Double(max(freeMinutes, total))))
            }
          }
        }
        .frame(height: 10)
        .padding(3)
        .background(.primary.opacity(0.06), in: Capsule())
      }
    }
    .padding(.top, 6)
  }

  func record(_ id: UUID) -> TaskRecord? { items.first { $0.id == id } }
  func title(_ id: UUID) -> String { record(id)?.title ?? "?" }
}

/// The window behind a ritual banner.
struct RitualWindow: View {
  @Bindable var model: AppModel
  @Environment(\.dismissWindow) private var dismissWindow

  var body: some View {
    Group {
      switch model.activeRitual {
      case .dailyPlanning: DailyPlanningView(model: model).padding(24)
      case .shutdown: ShutdownView(model: model).padding(24)
      case .weeklyReview: WeeklyReviewView(model: model)
      case .annualReview: AnnualReviewView(model: model)
      case nil:
        VStack(spacing: 12) {
          Text("Pick a ritual").font(.headline)
          HStack {
            ForEach(AppModel.ritualKinds, id: \.self) { kind in
              Button(AppModel.ritualTitles[kind]!) { model.activeRitual = kind }
            }
          }
          .buttonStyle(.bordered).buttonBorderShape(.capsule)
        }
        .padding(24)
      }
    }
    .frame(minWidth: 680, minHeight: 640, alignment: .topLeading)
    .windowPage()
    // Finishing or skipping a ritual closes its window.
    .onChange(of: model.activeRitual) { old, new in
      if old != nil && new == nil { dismissWindow(id: "ritual") }
    }
  }
}

struct DailyPlanningView: View {
  let model: AppModel
  /// Set once the FVP order is saved, so the chooser does not start again.
  @State private var ordered = false

  var body: some View {
    let now = Date()
    let today = model.todayView(at: now)
    let missed = model.nowView(at: now)?.missed ?? []
    let planned = today?.groups.flatMap(\.tasks) ?? []
    let records = planned.compactMap { model.record($0.id) }
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        Label("Daily planning", systemImage: "sunrise.fill").font(.title.weight(.bold))
        if !missed.isEmpty {
          RitualSection(
            "Missed yesterday or earlier", systemImage: "clock.badge.exclamationmark", tint: .orange
          ) {
            ForEach(missed) { MissedRow(model: model, task: $0) }
          }
        }
        RitualSection("Today's calendar", systemImage: "calendar") {
          ForEach(Array((today?.commitments ?? []).enumerated()), id: \.offset) { _, item in
            CommitmentRow(model: model, commitment: item, now: now).padding(.horizontal, -10)
          }
          if today?.commitments.isEmpty ?? true {
            Text("Nothing fixed today.").foregroundStyle(.secondary)
          }
        }
        RitualSection("Order today's tasks", systemImage: "list.number") {
          ForEach(model.warnings(at: now, dailyPlanCount: planned.count), id: \.self) {
            Label(model.describe($0), systemImage: "exclamationmark.triangle").foregroundStyle(
              .orange)
          }
          if records.count < 2 || ordered {
            Text(
              records.isEmpty
                ? "No tasks are available today."
                : ordered ? "Saved. The Now view follows this order." : "Only one task today:"
            )
            .foregroundStyle(.secondary)
            if records.count == 1 { taskRow(records[0]) }
          } else {
            Text(
              """
              These are the \(records.count) tasks available today. Compare them one at a time: \
              the first is marked, then for each next task say whether you want to do it more \
              than the marked one. Your answers become today's order.
              """
            )
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            ForEach(records, id: \.id) { taskRow($0) }
          }
        }
        if records.count >= 2 && !ordered {
          FVPChooser(
            model: model, items: records,
            freeMinutes: model.timeline(at: now)?.freeMinutesLeft
          ) { order in
            model.applyPlan(order)
            ordered = true
          }
        }
        HStack {
          Spacer()
          Button("Done") { model.finishRitual(.dailyPlanning, outcome: .done) }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
        }
      }
    }
  }

  func taskRow(_ record: TaskRecord) -> some View {
    HStack(spacing: 10) {
      TaskIcon()
      Text(record.title).lineLimit(1)
      Spacer()
      if let likely = record.estimateLikely {
        Text(compactDuration(likely)).font(.number(11.5, weight: .semibold))
          .foregroundStyle(.secondary)
      }
    }
    .font(.callout)
  }
}

struct ShutdownView: View {
  let model: AppModel
  @State private var looseEnds = ""

  var body: some View {
    let now = Date()
    VStack(alignment: .leading, spacing: 14) {
      Label("Shutdown", systemImage: "moon.fill").font(.title.weight(.bold))
      RitualSection("Done today", systemImage: "checkmark.circle", tint: .green) {
        let done = model.doneToday(at: now)
        ForEach(done, id: \.id) { item in
          RitualRow(title: Text(item.title)) {
            TaskIcon(systemName: "checkmark.circle.fill", color: .green)
          }
        }
        if done.isEmpty { Text("Nothing marked done today.").foregroundStyle(.secondary) }
      }
      RitualSection(
        "Anything still on your mind? One per line goes to the inbox.", systemImage: "tray"
      ) {
        TextEditor(text: $looseEnds).font(.body).scrollContentBackground(.hidden).frame(height: 90)
      }
      RitualSection("Waiting for", systemImage: "hourglass") {
        if model.waitingFor.isEmpty { Text("Nothing.").foregroundStyle(.secondary) }
        ForEach(model.waitingFor, id: \.id) { item in
          RitualRow(title: Text(item.title), detail: item.waitingFor.map { Text($0) }) {
            TaskIcon(systemName: "hourglass", color: .green)
          }
        }
      }
      Spacer()
      HStack {
        Spacer()
        Button("Shut down for today") {
          if !looseEnds.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            model.capture(looseEnds)
          }
          model.finishRitual(.shutdown, outcome: .done)
        }
        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
      }
    }
  }
}

/// A titled group in a ritual window: a section header, then each row of the content on a
/// grouped surface with a divider between rows. Buttons in it are small capsules.
struct RitualSection<Content: View>: View {
  let title: String
  let systemImage: String?
  let tint: Color
  @ViewBuilder let content: Content

  init(
    _ title: String, systemImage: String? = nil, tint: Color = .secondary,
    @ViewBuilder content: () -> Content
  ) {
    self.title = title
    self.systemImage = systemImage
    self.tint = tint
    self.content = content()
  }

  @Environment(\.onPage) private var onPage

  var body: some View {
    VStack(alignment: .leading, spacing: onPage ? 10 : 6) {
      GroupHeader(title: title, systemImage: systemImage, tint: tint)
      VStack(alignment: .leading, spacing: 0) {
        Group(subviews: content) { rows in
          ForEach(rows.indices, id: \.self) { index in
            if index > 0 { Divider().padding(.leading, onPage ? 14 : 12) }
            rows[index]
              .padding(.horizontal, onPage ? 14 : 12).padding(.vertical, onPage ? 10 : 8)
              .frame(maxWidth: .infinity, minHeight: onPage ? 44 : 36, alignment: .leading)
          }
        }
      }
      .group(radius: onPage ? 16 : 14)
      .buttonStyle(.bordered).buttonBorderShape(.capsule)
      .controlSize(onPage ? .regular : .small)
    }
  }
}

/// One of a few mutually exclusive answers, such as Achieved, Keep or Drop, as a segmented
/// control, so the chosen one shows.
struct ChoicePicker<Value: Hashable>: View {
  let options: [(value: Value, title: LocalizedStringKey)]
  let selection: Value?
  let choose: (Value) -> Void

  var body: some View {
    Picker(
      "Choice",
      selection: Binding(get: { selection }, set: { if let value = $0 { choose(value) } })
    ) {
      ForEach(options, id: \.value) { option in
        Text(option.title).tag(Optional(option.value))
      }
    }
    .pickerStyle(.segmented)
    .labelsHidden()
    .fixedSize()
  }
}

/// One row in a ritual section: an icon or symbol tile, a title with an optional detail line,
/// and the row's buttons.
struct RitualRow<Leading: View, Trailing: View>: View {
  let title: Text
  var detail: Text? = nil
  @ViewBuilder var leading: Leading
  @ViewBuilder var trailing: Trailing
  @Environment(\.onPage) private var onPage

  var body: some View {
    HStack(spacing: onPage ? 12 : 10) {
      leading
      VStack(alignment: .leading, spacing: onPage ? 2 : 1) {
        title.lineLimit(2)
        if let detail {
          detail.font(onPage ? .callout : .caption).foregroundStyle(.secondary).lineLimit(2)
        }
      }
      Spacer(minLength: 8)
      trailing
    }
  }
}

extension RitualRow where Trailing == EmptyView {
  init(title: Text, detail: Text? = nil, @ViewBuilder leading: () -> Leading) {
    self.init(title: title, detail: detail, leading: leading) { EmptyView() }
  }
}

/// The icon in front of a task row, as in the Today pane.
struct TaskIcon: View {
  var systemName = "circle"
  var color: Color = .secondary

  var body: some View {
    Image(systemName: systemName).font(.system(size: 14)).foregroundStyle(color)
      .frame(width: 24)
  }
}

/// A project's area tile, so projects and goals carry their area's colour in every ritual.
struct AreaTile: View {
  let model: AppModel
  let areaID: UUID?

  var body: some View {
    let kind = model.areas.first { $0.id == areaID }?.area.kind
    SymbolTile(systemName: kind?.symbol ?? "folder.fill", color: kind?.tint ?? .gray, size: 24)
  }
}

/// A task in plan order: its number, title and likely time. FVP's result and the Weekly
/// Review's plan show the order with it.
struct PlanRow: View {
  let number: Int
  let title: String
  let minutes: Int?

  var body: some View {
    HStack(spacing: 10) {
      Text("\(number)").font(.number(13)).foregroundStyle(Color.accentColor)
        .frame(width: 16)
      Text(title).lineLimit(1)
      Spacer()
      if let minutes {
        Text(compactDuration(minutes)).font(.number(11.5, weight: .semibold))
          .foregroundStyle(.secondary)
      }
    }
  }
}

/// The frame of the Weekly and Annual Review: a large title with the step, the step's content in
/// a scroll view, and Back, then Next or Finish review, on a glass bar that the content scrolls
/// under.
struct ReviewScaffold<Step, Content: View>: View
where Step: CaseIterable & RawRepresentable, Step.RawValue == Int {
  let title: LocalizedStringKey
  let systemImage: String
  @Binding var step: Step
  let stepTitle: String
  var showsButtons = true
  let finish: () -> Void
  @ViewBuilder let content: Content

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 24) {
        header
        content
      }
      .padding(.horizontal, 28).padding(.top, 22).padding(.bottom, 28)
      .frame(maxWidth: 780, alignment: .leading)
      .frame(maxWidth: .infinity)
    }
    .safeAreaBar(edge: .bottom) {
      if showsButtons { buttons }
    }
  }

  var index: Int { step.rawValue }
  var count: Int { Step.allCases.count }

  var header: some View {
    HStack(alignment: .center, spacing: 14) {
      SymbolTile(systemName: systemImage, color: .blue, size: 46)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.largeTitle.weight(.bold))
        Text("Step \(index + 1) of \(count): \(stepTitle)")
          .font(.title3.weight(.medium)).foregroundStyle(.secondary)
      }
      Spacer()
      HStack(spacing: 5) {
        ForEach(0..<count, id: \.self) { item in
          Capsule().fill(item <= index ? Color.accentColor : .primary.opacity(0.14))
            .frame(width: item == index ? 28 : 14, height: 6)
        }
      }
      .animation(.snappy, value: index)
      .accessibilityHidden(true)
    }
  }

  var buttons: some View {
    HStack {
      if index > 0 {
        Button("Back") { step = Step(rawValue: index - 1)! }.buttonStyle(.glass)
      }
      Spacer()
      if index == count - 1 {
        Button("Finish review", action: finish).buttonStyle(.glassProminent)
      } else {
        Button("Next") { step = Step(rawValue: index + 1)! }.buttonStyle(.glassProminent)
      }
    }
    .controlSize(.large)
    .padding(.horizontal, 24).padding(.vertical, 14)
  }
}
