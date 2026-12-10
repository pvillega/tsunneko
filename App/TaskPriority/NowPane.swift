import SwiftUI
import TaskPriorityCore

/// The main view: exactly one thing to do (C2), or the commitment that takes over (C3),
/// shown against today's day strip.
struct NowPane: View {
  let model: AppModel

  var body: some View {
    TimelineView(.everyMinute) { context in
      if let view = model.nowView(at: context.date) {
        let timeline = model.timeline(at: context.date)
        VStack(alignment: .leading, spacing: 10) {
          if let timeline {
            DayStrip(timeline: timeline, pickMinutes: pickMinutes(view.decision))
          }
          if !view.allDay.isEmpty { AllDayStrip(model: model, events: view.allDay) }
          if !view.missed.isEmpty { MissedList(model: model, tasks: view.missed) }
          DecisionCard(model: model, decision: view.decision, timeline: timeline, now: context.date)
          if case .task = view.decision, let next = timeline?.next {
            NextCommitmentRow(block: next, now: context.date)
          }
          if let waiting = view.waiting.first { WaitingLine(model: model, project: waiting) }
        }
      } else {
        Text("Nothing to show yet.").foregroundStyle(.secondary)
      }
    }
  }

  func pickMinutes(_ decision: NowDecision) -> Int? {
    if case .task(let pick) = decision { return pick.task.estimate?.likely }
    return nil
  }
}

struct DecisionCard: View {
  let model: AppModel
  let decision: NowDecision
  let timeline: DayTimeline?
  let now: Date

  var body: some View {
    switch decision {
    case .commitment(let commitment):
      CommitmentCard(model: model, commitment: commitment, now: now)
    case .task(let pick):
      TaskCard(model: model, pick: pick, timeline: timeline)
    case .nothing:
      VStack(alignment: .leading, spacing: 4) {
        Label("Nothing to do right now", systemImage: "cup.and.saucer.fill")
          .font(.title3.weight(.semibold))
        Text("No next action is available. Clarify the inbox or enjoy the break.")
          .font(.callout).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      .card()
    }
  }
}

struct TaskCard: View {
  let model: AppModel
  let pick: Pick
  let timeline: DayTimeline?
  @State private var note = ""
  @State private var showingSnooze = false

  var body: some View {
    let record = model.record(pick.task.id)
    // The same number as the menu-bar countdown and the next-commitment row.
    let free = timeline?.minutesUntilLeave
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        // Accent text is hard to read on mid-tone glass, so only the icon carries the accent.
        Label {
          Text("Do this next")
        } icon: {
          Image(systemName: "scope").foregroundStyle(Color.accentColor)
        }
        .font(.caption.weight(.semibold))
        Spacer()
        if let free {
          HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text("\(free)").font(.number(15))
            Text("min free").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
          }
        }
      }
      Text(pick.task.title)
        .font(.title2.weight(.semibold))
        .fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 6) {
        if let place { Chip(text: place.name, systemImage: place.symbol, tint: place.tint) }
        Chip(text: why, systemImage: nil, tint: .secondary)
      }
      if let resume = record?.resumeNote {
        Label(resume, systemImage: "bookmark.fill").font(.caption).foregroundStyle(.secondary)
      }
      if let estimate = pick.task.estimate {
        FitBar(
          estimate: estimate, minutesFree: free, takeoverMinutes: timeline?.minutesUntilTakeover,
          wallLabel: wallLabel)
      }
      HStack(spacing: 8) {
        Button {
          model.guideCompleted(pick.task.id)
        } label: {
          Label("Done", systemImage: "checkmark").fontWeight(.semibold)
        }
        .capsuleButton(prominent: true)
        .buttonBorderShape(.capsule)
        .keyboardShortcut(.return, modifiers: .command)
        Button("Snooze…") { showingSnooze = true }
          .capsuleButton()
          .buttonBorderShape(.capsule)
          .popover(isPresented: $showingSnooze, arrowEdge: .bottom) {
            SnoozePopover(note: $note) { preset in
              model.snooze(pick.task.id, preset, note: note)
              showingSnooze = false
              note = ""
            }
          }
        Menu {
          Button("Waiting for") { model.setStatus(pick.task.id, .waiting) }
          Button("Someday") { model.setStatus(pick.task.id, .someday) }
          Button("Back to inbox") { model.setStatus(pick.task.id, .inbox) }
          Divider()
          Button("Drop", role: .destructive) { model.drop(pick.task.id) }
        } label: {
          Image(systemName: "ellipsis").frame(width: 34, height: 34).contentShape(.circle)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .glassEffect(.regular.interactive(), in: .circle)
        .help("Change status")
      }
      .controlSize(.large)
    }
    .card()
  }

  var wallLabel: String? {
    guard let next = timeline?.nextToLeave else { return nil }
    let time = next.leaveBy.formatted(date: .omitted, time: .shortened)
    return next.leaveBy < next.start
      ? "leave \(time) · \(next.commitment.title)" : "\(time) \(next.commitment.title)"
  }

  /// The project, or the area for single actions.
  var place: (name: String, symbol: String, tint: Color)? {
    let area = model.areas.first { $0.id == pick.task.areaID }
    let kind = area?.area.kind ?? .personal
    if let project = model.projects.first(where: { $0.id == pick.task.projectID }) {
      return (project.name, kind.symbol, kind.tint)
    }
    return area.map { ($0.name, kind.symbol, kind.tint) }
  }

  var why: String {
    switch pick.reason {
    case .cueDue: "Its time has come"
    case .starving(_, let days?): "Untouched \(days) working days"
    case .starving(_, nil): "Behind its share"
    case .planOrder(let workHours): workHours ? "First in your work plan" : "First in your plan"
    }
  }
}

struct Chip: View {
  let text: String
  let systemImage: String?
  let tint: Color

  var body: some View {
    HStack(spacing: 4) {
      if let systemImage { Image(systemName: systemImage) }
      Text(text).lineLimit(1)
    }
    .font(.caption.weight(.medium))
    .foregroundStyle(tint)
    .padding(.horizontal, 8)
    .frame(height: 22)
    .background(tint.opacity(0.12), in: Capsule())
  }
}

struct SnoozePopover: View {
  @Binding var note: String
  let choose: (SnoozePreset) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Where were you? (optional)").font(.caption).foregroundStyle(.secondary)
      TextField("Ready-to-resume note", text: $note).frame(width: 220)
        .textFieldStyle(.roundedBorder)
      ForEach(SnoozePreset.allCases, id: \.self) { preset in
        Button(label(preset)) { choose(preset) }.buttonStyle(.link)
      }
    }
    .padding(14)
  }

  func label(_ preset: SnoozePreset) -> String {
    switch preset {
    case .oneHour: "For an hour"
    case .laterToday: "Later today (3 hours)"
    case .tomorrow: "Tomorrow morning"
    case .nextWeek: "Next week"
    }
  }
}

/// The commitment that has taken over the Now view.
struct CommitmentCard: View {
  let model: AppModel
  let commitment: Commitment
  let now: Date

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Label(label, systemImage: "calendar").font(.caption.weight(.semibold))
          .foregroundStyle(.orange)
        Spacer()
        if start > now { BigNumber(minutes: Int(start.timeIntervalSince(now) / 60), size: 20) }
      }
      Text(commitment.title).font(.title2.weight(.semibold))
        .fixedSize(horizontal: false, vertical: true)
      Text(detail).font(.callout).foregroundStyle(.secondary)
      HStack(spacing: 8) {
        switch commitment {
        case .event(let event):
          Button("Done") { model.mark(event, .done) }.capsuleButton(prominent: true)
          Button("Skip") { model.mark(event, .skipped) }.capsuleButton()
        case .appointment(let task):
          Button("Done") { model.guideCompleted(task.id) }.capsuleButton(prominent: true)
        }
      }
      .buttonBorderShape(.capsule)
      .controlSize(.large)
    }
    .card(tint: .orange)
  }

  var start: Date {
    switch commitment {
    case .event(let event): event.start
    case .appointment(let task): task.time ?? now
    }
  }

  var label: String { start > now ? "Coming up" : "Happening now" }

  var detail: String {
    let time = start.formatted(date: .omitted, time: .shortened)
    if case .event(let event) = commitment, let travel = event.travelMinutes, start > now {
      let leave = start.addingTimeInterval(-Double(travel) * 60)
      return
        "Starts \(time). Leave by \(leave.formatted(date: .omitted, time: .shortened)) (\(travel) min travel)."
    }
    return start > now ? "Starts \(time)." : "Started \(time)."
  }
}

/// The next commitment under the pick, with a big countdown.
struct NextCommitmentRow: View {
  let block: DayTimeline.Block
  let now: Date

  var body: some View {
    HStack(spacing: 10) {
      SymbolTile(systemName: "calendar", color: .orange)
      VStack(alignment: .leading, spacing: 1) {
        Text(block.commitment.title).fontWeight(.semibold).lineLimit(1)
        Text(
          "\(block.start.formatted(date: .omitted, time: .shortened))–\(block.end.formatted(date: .omitted, time: .shortened))"
        )
        .font(.number(11, weight: .semibold)).foregroundStyle(.secondary)
      }
      Spacer()
      // Counts to when to leave, as the menu-bar countdown does.
      BigNumber(minutes: max(0, Int((block.leaveBy.timeIntervalSince(now) / 60).rounded(.up))))
    }
    .padding(10)
    .group()
  }
}

struct AllDayStrip: View {
  let model: AppModel
  let events: [CalendarEvent]

  var body: some View {
    VStack(spacing: 0) {
      ForEach(events, id: \.key) { event in
        HStack(spacing: 8) {
          Image(systemName: "sun.max.fill").foregroundStyle(.yellow)
          Text(event.title).lineLimit(1)
          Spacer()
          Button("Done") { model.mark(event, .done) }
          Button("Skip") { model.mark(event, .skipped) }
        }
        .capsuleButton().buttonBorderShape(.capsule).controlSize(.small)
        .font(.callout)
        .padding(.horizontal, 10).frame(minHeight: 32)
      }
    }
    .group()
  }
}

struct MissedList: View {
  let model: AppModel
  let tasks: [TaskItem]

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      GroupHeader(title: "Missed", systemImage: "exclamationmark.circle.fill", tint: .red)
      VStack(spacing: 0) {
        ForEach(tasks) { MissedRow(model: model, task: $0).padding(.horizontal, 10) }
      }
      .group()
    }
  }
}

/// A missed appointment or cue, the same in the Now view and in daily planning.
struct MissedRow: View {
  let model: AppModel
  let task: TaskItem

  var body: some View {
    HStack(spacing: 8) {
      Text(task.title).lineLimit(1)
      Text(task.time?.formatted(date: .abbreviated, time: .shortened) ?? "")
        .font(.caption).foregroundStyle(.secondary)
      Spacer()
      Button("Done") { model.guideCompleted(task.id) }
      Button("Drop") { model.drop(task.id) }
    }
    .capsuleButton().buttonBorderShape(.capsule).controlSize(.small)
    .font(.callout)
    .frame(minHeight: 32)
  }
}

struct WaitingLine: View {
  let model: AppModel
  let project: Project

  var body: some View {
    HStack(spacing: 10) {
      SymbolTile(systemName: "hourglass", color: .green)
      VStack(alignment: .leading, spacing: 1) {
        Text(project.name).fontWeight(.semibold).lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)
        Text("Behind its share this week").font(.caption).foregroundStyle(.secondary)
      }
      Spacer()
      Button("Swap to this project") { model.swap(to: project.id) }
        .capsuleButton().buttonBorderShape(.capsule).controlSize(.small)
    }
    .padding(10)
    .group()
  }
}
