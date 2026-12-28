import SwiftUI
import TaskPriorityCore

/// The main view: exactly one thing to do (C2), or the commitment that takes over (C3),
/// shown against today's day strip.
struct NowPane: View {
  let model: AppModel

  var body: some View {
    TimelineView(.everyMinute) { context in
      if let view = model.nowView(at: context.now) {
        let timeline = model.timeline(at: context.now)
        VStack(alignment: .leading, spacing: 14) {
          if let timeline {
            DayStrip(timeline: timeline, pickMinutes: pickMinutes(view.decision))
          }
          if !view.allDay.isEmpty { AllDayStrip(model: model, events: view.allDay) }
          if !view.missed.isEmpty { MissedList(model: model, tasks: view.missed) }
          DecisionCard(model: model, decision: view.decision, timeline: timeline, now: context.now)
          if case .task = view.decision, let timeline, let next = timeline.next {
            DepartureRow(block: next, timeline: timeline)
          }
          if let waiting = view.waiting.first { WaitingLine(model: model, project: waiting) }
        }
      } else {
        Text("Nothing to show yet.").foregroundStyle(.secondaryText)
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
        .onChange(of: pick.task.id, initial: true) {
          // Done or Snooze can reveal the next pick without reopening the panel or syncing.
          model.recordPickShown(at: now)
        }
    case .nothing:
      Focus(rule: Meridian.accent) {
        Text("Nothing to do right now").font(Meridian.title(28))
          .fixedSize(horizontal: false, vertical: true)
        Text("No next action is available. Clarify the inbox or enjoy the break.")
          .font(.callout).foregroundStyle(.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
      }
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
    Focus(rule: Meridian.accent) {
      Eyebrow(text: place.map { String(localized: "\($0) · \(why)") } ?? why)
      Text(pick.task.title)
        .accessibilityIdentifier("nowTitle")
        .font(Meridian.title(30)).tracking(-0.6)
        .fixedSize(horizontal: false, vertical: true)
      fit
      if let resume = record?.resumeNote {
        Label(resume, systemImage: "bookmark.fill")
          .font(Meridian.title(15)).foregroundStyle(.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
      }
      HStack(spacing: 8) {
        Button {
          model.guideCompleted(pick.task.id)
        } label: {
          Label("Done", systemImage: "checkmark").fontWeight(.semibold)
        }
        .capsuleButton(prominent: true)
        .keyboardShortcut(.return, modifiers: .command)
        Button("Snooze…") { showingSnooze = true }
          .capsuleButton()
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
          Text("Change status…")
        }
        .accessibilityLabel("Change status")
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .capsuleButton()
        .fixedSize()
        .help("Change status")
      }
      .buttonBorderShape(.capsule)
      .controlSize(.large)
      .padding(.top, 2)
    }
  }

  /// The likely estimate against the time until you need to leave for the next commitment (the
  /// same number as the menu-bar countdown), amber when it does not fit.
  @ViewBuilder var fit: some View {
    let free = timeline?.minutesUntilLeave
    Group {
      if let likely = pick.task.estimate?.likely {
        if let free, likely > free {
          Text("\(likely) min likely · \(likely - free) min over").foregroundStyle(Meridian.warn)
        } else if let free {
          Text("\(likely) min likely · \(free - likely) min spare")
        } else {
          Text("\(likely) min likely")
        }
      } else {
        Text("No estimate")
      }
    }
    .font(.body).foregroundStyle(.secondaryText)
  }

  /// The project, or the area for single actions.
  var place: String? {
    model.projects.first { $0.id == pick.task.projectID }?.name
      ?? model.areas.first { $0.id == pick.task.areaID }?.name
  }

  var why: String {
    switch pick.reason {
    case .cueDue: String(localized: "Its time has come")
    case .starving(_, let days?): String(localized: "Untouched \(days) working days")
    case .starving(_, nil): String(localized: "Behind its share")
    case .planOrder(let workHours):
      workHours
        ? String(localized: "First in your work plan") : String(localized: "First in your plan")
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
    .foregroundStyle(
      tint == .secondary ? AnyShapeStyle(.secondaryText) : AnyShapeStyle(.readable(tint))
    )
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
      Text("Where were you? (optional)").font(.caption).foregroundStyle(.secondaryText)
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

/// Margin's focus block: a thin coloured rule down the left of the content.
struct Focus<Content: View>: View {
  let rule: Color
  @ViewBuilder var content: Content

  var body: some View {
    HStack(alignment: .top, spacing: 18) {
      Rectangle().fill(rule).frame(width: 2)
      VStack(alignment: .leading, spacing: 12) { content }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .fixedSize(horizontal: false, vertical: true)
  }
}

/// The commitment that has taken over the Now view.
struct CommitmentCard: View {
  let model: AppModel
  let commitment: Commitment
  let now: Date

  var body: some View {
    Focus(rule: tint) {
      Eyebrow(text: label, color: tint)
      Text(commitment.title).font(Meridian.title(30)).tracking(-0.6)
        .fixedSize(horizontal: false, vertical: true)
      Text(detail).foregroundStyle(.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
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
      if case .event = commitment {
        Text("Only your log changes. Calendar stays untouched.")
          .font(.callout).foregroundStyle(.secondaryText)
      }
    }
  }

  /// Red while you should be on your way: it takes over at leave-by, before the start.
  var tint: Color { start > now ? Meridian.red : Meridian.accent }

  var start: Date {
    switch commitment {
    case .event(let event): event.start
    case .appointment(let task): task.time ?? now
    }
  }

  var label: String {
    guard start > now else { return String(localized: "Happening now") }
    if case .event(let event) = commitment, let travel = event.travelMinutes {
      let leave = start.addingTimeInterval(-Double(travel) * 60)
      return String(
        localized: "Time to go · Leave by \(leave.formatted(date: .omitted, time: .shortened))")
    }
    return String(localized: "Time to go")
  }

  var detail: String {
    let time = start.formatted(date: .omitted, time: .shortened)
    guard start > now else { return String(localized: "Started \(time).") }
    // Counts down to the start, as the menu-bar countdown does once you are on your way.
    let left = countdown(Int((start.timeIntervalSince(now) / 60).rounded(.up)))
    if case .event(let event) = commitment, let travel = event.travelMinutes {
      return String(localized: "Starts \(time), in \(left). \(travel) min travel.")
    }
    return String(localized: "Starts \(time), in \(left).")
  }
}

/// The next commitment under the pick: its details on the left, the countdown to leave-by (its
/// start, or its start minus travel time) on the right. Amber in the heads-up minutes before it.
struct DepartureRow: View {
  let block: DayTimeline.Block
  let timeline: DayTimeline

  var body: some View {
    let minutes = timeline.minutes(until: block.leaveBy)
    let headsUp = timeline.isHeadsUp
    let leave = block.leaveBy.formatted(date: .omitted, time: .shortened)
    HStack(alignment: .center, spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(block.commitment.title).font(.system(size: 16, weight: .semibold))
          .fixedSize(horizontal: false, vertical: true)
        Group {
          if travel > 0 {
            Text("\(times) · \(travel) min travel")
          } else {
            Text(times)
          }
        }
        .font(.callout).foregroundStyle(.secondaryText)
      }
      Spacer(minLength: 8)
      VStack(alignment: .trailing, spacing: 2) {
        Group {
          if travel > 0 {
            Text("Leave in \(countdown(minutes))")
          } else {
            Text("Next in \(countdown(minutes))")
          }
        }
        .font(.system(size: 20, weight: .semibold)).monospacedDigit()
        .foregroundStyle(headsUp ? Meridian.warn : Meridian.accent)
        Group {
          if travel > 0 {
            Text("Leave by \(Text(leave).fontWeight(.semibold))")
          } else {
            Text("Starts \(Text(leave).fontWeight(.semibold))")
          }
        }
        .font(.callout).foregroundStyle(.secondaryText)
      }
      .multilineTextAlignment(.trailing)
    }
    .padding(.top, 14)
    .overlay(alignment: .top) { Rectangle().fill(Meridian.line).frame(height: 1) }
    .accessibilityElement(children: .combine)
  }

  var times: String {
    (block.start..<block.end).formatted(.interval.hour().minute())
  }

  var travel: Int { Int(block.start.timeIntervalSince(block.leaveBy) / 60) }
}

/// Minutes as the locale writes a short duration, such as "35 min" or "1 hr, 20 min".
func countdown(_ minutes: Int) -> String {
  Duration.seconds(minutes * 60).formatted(
    .units(allowed: [.hours, .minutes], width: .abbreviated))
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
  var source: ActionSource = .now

  var body: some View {
    HStack(spacing: 8) {
      Text(task.title).lineLimit(1)
      Text(task.time?.formatted(date: .abbreviated, time: .shortened) ?? "")
        .font(.caption).foregroundStyle(.secondaryText)
      Spacer()
      Button("Done") { model.guideCompleted(task.id, source: source) }
      Button("Drop") { model.drop(task.id, source: source) }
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
      Text("\(project.name) · Behind its share this week")
        .font(.callout).foregroundStyle(.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 4)
      Button("Swap to this project") { model.swap(to: project.id) }
        .buttonStyle(.borderless)
        .fontWeight(.semibold)
        .foregroundStyle(Meridian.accent)
    }
    .padding(.top, 14)
    .overlay(alignment: .top) { Rectangle().fill(Meridian.line).frame(height: 1) }
  }
}
