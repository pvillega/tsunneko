import SwiftUI
import TaskPriorityCore

/// The main view: exactly one thing to do (C2), or the commitment that takes over (C3).
struct NowPane: View {
  let model: AppModel

  var body: some View {
    TimelineView(.everyMinute) { timeline in
      if let view = model.nowView(at: timeline.date) {
        VStack(alignment: .leading, spacing: 10) {
          if !view.allDay.isEmpty { AllDayStrip(model: model, events: view.allDay) }
          if !view.missed.isEmpty { MissedList(model: model, tasks: view.missed) }
          DecisionCard(model: model, decision: view.decision, now: timeline.date)
          if let waiting = view.waiting.first { WaitingLine(model: model, project: waiting) }
        }
      } else {
        Text("Nothing to show yet.").foregroundStyle(.secondary)
      }
    }
  }
}

struct DecisionCard: View {
  let model: AppModel
  let decision: NowDecision
  let now: Date

  var body: some View {
    switch decision {
    case .commitment(let commitment):
      CommitmentCard(model: model, commitment: commitment, now: now)
    case .task(let pick):
      TaskCard(model: model, pick: pick)
    case .nothing:
      VStack(alignment: .leading, spacing: 4) {
        Text("Nothing to do right now").font(.title3.weight(.semibold))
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
  @State private var note = ""
  @State private var showingSnooze = false

  var body: some View {
    let record = model.record(pick.task.id)
    VStack(alignment: .leading, spacing: 8) {
      Text("Do this next").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        .textCase(.uppercase)
      Text(pick.task.title).font(.title3.weight(.semibold)).fixedSize(
        horizontal: false, vertical: true)
      Text(why).font(.caption).foregroundStyle(.secondary)
      if let resume = record?.resumeNote {
        Label(resume, systemImage: "bookmark").font(.caption)
      }
      HStack {
        Button("Done") { model.complete(pick.task.id) }
          .buttonStyle(.borderedProminent)
          .keyboardShortcut(.return, modifiers: .command)
        Button("Snooze…") { showingSnooze = true }
          .popover(isPresented: $showingSnooze, arrowEdge: .bottom) {
            SnoozePopover(note: $note) { preset in
              model.snooze(pick.task.id, preset, note: note)
              showingSnooze = false
              note = ""
            }
          }
        Menu("Status") {
          Button("Waiting for…") { model.setStatus(pick.task.id, .waiting) }
          Button("Someday") { model.setStatus(pick.task.id, .someday) }
          Button("Back to inbox") { model.setStatus(pick.task.id, .inbox) }
          Divider()
          Button("Drop") { model.setStatus(pick.task.id, .dropped) }
        }
        .fixedSize()
      }
    }
    .card()
  }

  var why: String {
    let project = model.projects.first { $0.id == pick.task.projectID }?.name
    let area = model.areas.first { $0.id == pick.task.areaID }?.name ?? ""
    let place = project.map { "\($0) · \(area)" } ?? area
    switch pick.reason {
    case .cueDue: return "\(place). Its time has come."
    case .starving(_, let days?): return "\(place). Untouched for \(days) working days."
    case .starving(_, nil): return "\(place). Behind its share of your week."
    case .planOrder(let workHours):
      return "\(place). First in your plan\(workHours ? " during work hours" : "")."
    }
  }
}

struct SnoozePopover: View {
  @Binding var note: String
  let choose: (SnoozePreset) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Where were you? (optional)").font(.caption)
      TextField("Ready-to-resume note", text: $note).frame(width: 220)
      ForEach(SnoozePreset.allCases, id: \.self) { preset in
        Button(label(preset)) { choose(preset) }.buttonStyle(.link)
      }
    }
    .padding(12)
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

struct CommitmentCard: View {
  let model: AppModel
  let commitment: Commitment
  let now: Date

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(label).font(.caption.weight(.semibold)).foregroundStyle(.orange).textCase(.uppercase)
      Text(commitment.title).font(.title3.weight(.semibold))
      Text(detail).font(.caption).foregroundStyle(.secondary)
      HStack {
        switch commitment {
        case .event(let event):
          Button("Done") { model.mark(event, .done) }.buttonStyle(.borderedProminent)
          Button("Skip") { model.mark(event, .skipped) }
        case .appointment(let task):
          Button("Done") { model.complete(task.id) }.buttonStyle(.borderedProminent)
        }
      }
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

struct AllDayStrip: View {
  let model: AppModel
  let events: [CalendarEvent]

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      ForEach(events, id: \.key) { event in
        HStack {
          Image(systemName: "calendar").foregroundStyle(.secondary)
          Text(event.title).lineLimit(1)
          Spacer()
          Button("Done") { model.mark(event, .done) }.controlSize(.small)
          Button("Skip") { model.mark(event, .skipped) }.controlSize(.small)
        }
        .font(.callout)
      }
    }
  }
}

struct MissedList: View {
  let model: AppModel
  let tasks: [TaskItem]

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text("Missed").font(.caption.weight(.semibold)).foregroundStyle(.red)
      ForEach(tasks) { MissedRow(model: model, task: $0).font(.callout) }
    }
    .controlSize(.small)
  }
}

/// A missed appointment or cue, the same in the Now view and in daily planning.
struct MissedRow: View {
  let model: AppModel
  let task: TaskItem

  var body: some View {
    HStack {
      Text(task.title).lineLimit(1)
      Text(task.time?.formatted(date: .abbreviated, time: .shortened) ?? "")
        .font(.caption).foregroundStyle(.secondary)
      Spacer()
      Button("Done") { model.complete(task.id) }
      Button("Drop") { model.setStatus(task.id, .dropped) }
    }
  }
}

struct WaitingLine: View {
  let model: AppModel
  let project: Project

  var body: some View {
    HStack {
      Image(systemName: "hourglass").foregroundStyle(.secondary)
      Text("Waiting: \(project.name)").font(.callout)
      Spacer()
      Button("Swap to this project") { model.swap(to: project.id) }.controlSize(.small)
    }
  }
}

extension View {
  func card(tint: Color = .accentColor) -> some View {
    padding(12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tint.opacity(0.2)))
  }
}
