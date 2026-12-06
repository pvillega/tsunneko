import SwiftUI
import TaskPriorityCore
import TaskPriorityStore

/// The inbox (Q2) and the clarify flow (flow 2).
struct InboxPane: View {
  let model: AppModel
  @State private var clarifying: UUID?

  var body: some View {
    let items = model.inbox
    if let id = clarifying, let record = items.first(where: { $0.id == id }) {
      ClarifyForm(model: model, record: record) { clarifying = nil }
    } else if items.isEmpty {
      Text("Inbox zero.").foregroundStyle(.secondary)
    } else {
      VStack(alignment: .leading, spacing: 6) {
        ForEach(items, id: \.id) { item in
          HStack {
            Text(item.title).lineLimit(1)
            Spacer()
            Button("Clarify") { clarifying = item.id }.controlSize(.small)
          }
        }
        Button("Clarify first item") { clarifying = items.first?.id }
          .buttonStyle(.borderedProminent)
          .padding(.top, 4)
      }
    }
  }
}

/// GTD's clarify questions as one short form: what is it, is it actionable, what is the next
/// action, where does it belong, and when can it be done.
struct ClarifyForm: View {
  enum Choice: String, CaseIterable, Identifiable {
    case next = "Next action"
    case waiting = "Waiting for"
    case someday = "Someday"
    case done = "Done (< 2 min)"
    case drop = "Drop"
    var id: String { rawValue }
  }

  let model: AppModel
  let record: TaskRecord
  let close: () -> Void

  @State private var title = ""
  @State private var choice = Choice.next
  @State private var areaID: UUID?
  @State private var projectID: UUID?
  @State private var who = ""
  @State private var hasDefer = false
  @State private var deferUntil = Date()
  @State private var hasTime = false
  @State private var time = Date()
  @State private var appointment = false
  @State private var hasDeadline = false
  @State private var deadline = Date()
  @State private var estimate = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Clarify").font(.headline)
      Text(record.title).font(.callout).foregroundStyle(.secondary)
      TextField("Next action, verb first (\"Email Ana the draft\")", text: $title)
        .textFieldStyle(.roundedBorder)
      Picker("Is it actionable?", selection: $choice) {
        ForEach(Choice.allCases) { Text($0.rawValue).tag($0) }
      }
      if choice == .waiting {
        TextField("Waiting for whom?", text: $who).textFieldStyle(.roundedBorder)
      }
      if choice != .someday {
        Picker("Area", selection: $areaID) {
          Text("Choose…").tag(UUID?.none)
          ForEach(model.areas, id: \.id) { Text($0.name).tag(Optional($0.id)) }
        }
        Picker("Project", selection: $projectID) {
          Text("Single action").tag(UUID?.none)
          ForEach(model.projects.filter { $0.areaId == areaID && $0.status == .active }, id: \.id) {
            Text($0.name).tag(Optional($0.id))
          }
        }
      }
      if choice == .next {
        Toggle("Not before", isOn: $hasDefer)
        if hasDefer {
          DatePicker("", selection: $deferUntil, displayedComponents: .date).labelsHidden()
        }
        Toggle("At a time of day", isOn: $hasTime)
        if hasTime {
          DatePicker("", selection: $time).labelsHidden()
          Picker("", selection: $appointment) {
            Text("Cue: show it from then").tag(false)
            Text("Appointment: like a calendar event").tag(true)
          }
          .pickerStyle(.radioGroup)
          .labelsHidden()
        }
        Toggle("Real deadline (rare)", isOn: $hasDeadline)
        if hasDeadline {
          DatePicker("", selection: $deadline, displayedComponents: .date).labelsHidden()
        }
        TextField("Estimate in minutes: min-likely-max, e.g. 15-30-60", text: $estimate)
          .textFieldStyle(.roundedBorder)
      }
      HStack {
        Button("Save") { save() }
          .buttonStyle(.borderedProminent)
          .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
          .keyboardShortcut(.return, modifiers: .command)
        Button("Cancel", action: close)
      }
    }
    .onAppear(perform: load)
  }

  func load() {
    title = record.title
    areaID = record.areaId
    projectID = record.projectId
    if let date = record.deferUntil {
      hasDefer = true
      deferUntil = date
    }
    if let date = record.time {
      hasTime = true
      time = date
    }
    if let date = record.deadline {
      hasDeadline = true
      deadline = date
    }
    if let min = record.estimateMin, let likely = record.estimateLikely,
      let max = record.estimateMax
    {
      estimate = "\(min)-\(likely)-\(max)"
    }
  }

  var parsedEstimate: EstimateRange? {
    let parts = estimate.split(separator: "-").compactMap {
      Int($0.trimmingCharacters(in: .whitespaces))
    }
    guard parts.count == 3, parts[0] <= parts[1], parts[1] <= parts[2] else { return nil }
    return EstimateRange(min: parts[0], likely: parts[1], max: parts[2])
  }

  func save() {
    let outcome: Clarification.Outcome =
      switch choice {
      case .next: .next
      case .waiting: .waiting(who: who, followUp: nil)
      case .someday: .someday
      case .done: .done
      case .drop: .drop
      }
    let answer = Clarification(
      title: title.trimmingCharacters(in: .whitespaces), outcome: outcome, areaID: areaID,
      projectID: projectID,
      deferUntil: hasDefer ? Calendar.current.startOfDay(for: deferUntil) : nil,
      deadline: hasDeadline ? deadline : nil, time: hasTime ? time : nil,
      timedKind: appointment ? .appointment : .cue, estimate: parsedEstimate)
    model.clarify(record.id, answer)
    if model.lastError == nil { close() }
  }
}
