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
      Text("Inbox zero.").foregroundStyle(.secondaryText)
    } else {
      VStack(alignment: .leading, spacing: 8) {
        Eyebrow(text: String(localized: "Inbox · \(items.count) left"))
        VStack(alignment: .leading, spacing: 0) {
          ForEach(items, id: \.id) { item in
            VStack(alignment: .leading, spacing: 2) {
              HStack {
                Text(item.title).lineLimit(1)
                Spacer()
                Button("Clarify") { clarifying = item.id }.capsuleButton().controlSize(.small)
              }
              if let other = item.possibleDuplicateOf.flatMap(model.record) {
                HStack(spacing: 6) {
                  Text("Possible duplicate of “\(other.title)”")
                    .font(.caption).foregroundStyle(.readable(.orange)).lineLimit(1)
                  Spacer()
                  Button("Merge") { model.merge([other.id, item.id]) }.capsuleButton()
                    .controlSize(.mini)
                  Button("Keep both") { model.notDuplicate(item.id) }.capsuleButton()
                    .controlSize(.mini)
                }
              }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
          }
        }
        .group()
        DuplicateGroups(model: model)
        HStack {
          Button("Clarify first item") { clarifying = items.first?.id }
            .capsuleButton(prominent: true)
          // The Codex batch; the Mac App Store build has no Codex (AppModel+Intelligence).
          #if !APP_STORE
            Button(
              model.duplicateSearch == .running ? "Looking for duplicates…" : "Find duplicates"
            ) {
              model.findDuplicates()
            }
            .capsuleButton()
            .disabled(model.duplicateSearch == .running)
            .help(model.codexStatus)
          #endif
        }
        .buttonBorderShape(.capsule)
        .padding(.top, 4)
      }
    }
  }
}

/// Groups from the Codex batch; each merge needs the owner's click (Q15).
struct DuplicateGroups: View {
  let model: AppModel

  var body: some View {
    if case .found(let groups) = model.duplicateSearch {
      VStack(alignment: .leading, spacing: 4) {
        Label(
          groups.isEmpty ? "No duplicates found." : "Likely duplicates",
          systemImage: "square.on.square"
        )
        .font(.caption.weight(.semibold))
        .foregroundStyle(
          groups.isEmpty ? AnyShapeStyle(.secondaryText) : AnyShapeStyle(.readable(.orange)))
        ForEach(groups, id: \.self) { group in
          HStack(alignment: .top) {
            VStack(alignment: .leading) {
              ForEach(group, id: \.self) { id in
                Text("• " + (model.record(id)?.title ?? "?")).font(.caption).lineLimit(1)
              }
            }
            Spacer()
            Button("Merge") { model.merge(group) }.capsuleButton().controlSize(.mini)
          }
        }
      }
      .padding(10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .group()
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
  @State private var deferUntil = AppClock.now
  @State private var hasTime = false
  @State private var time = AppClock.now
  @State private var appointment = false
  @State private var hasDeadline = false
  @State private var deadline = AppClock.now
  @State private var estimate = ""
  @State private var estimateNote = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        SymbolTile(systemName: "tray.and.arrow.down.fill", color: .blue, size: 24)
        VStack(alignment: .leading, spacing: 1) {
          Text("Clarify").font(.headline)
          Text(record.title).font(.callout).foregroundStyle(.secondaryText).lineLimit(2)
        }
      }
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
          ForEach(areaProjects, id: \.id) { Text($0.name).tag(Optional($0.id)) }
        }
        // Save sends the project, so it must be one the picker shows.
        .onChange(of: areaID) { dropHiddenProject() }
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
        TextField("Estimate in minutes: min-likely-max, e.g. 15-30-60", text: $estimate)
          .textFieldStyle(.roundedBorder)
        if estimateIsInvalid {
          Text("Write three numbers, smallest first, such as 15-30-60.")
            .font(.caption).foregroundStyle(.red)
        } else if !estimateNote.isEmpty {
          Text(estimateNote).font(.caption).foregroundStyle(.secondaryText)
        }
        // Secondary on purpose: a date on a reminder means "not before"; real deadlines are rare.
        Toggle("Real deadline (rare)", isOn: $hasDeadline)
          .controlSize(.small)
          .foregroundStyle(.secondaryText)
        if hasDeadline {
          DatePicker("", selection: $deadline, displayedComponents: .date)
            .labelsHidden()
            .controlSize(.small)
          Text("Only for a date it truly must be done by.")
            .font(.caption)
            .foregroundStyle(.secondaryText)
        }
      }
      HStack {
        Button("Save") { save() }
          .capsuleButton(prominent: true)
          .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || estimateIsInvalid)
          .keyboardShortcut(.return, modifiers: .command)
        Button("Cancel", action: close).capsuleButton()
      }
      .buttonBorderShape(.capsule)
    }
    .onAppear(perform: load)
    .task { await suggestEstimate() }
  }

  /// Asks Codex for an estimate in the background (R4-Q2); fills the field only if it is still empty.
  /// The Mac App Store build has no Codex, so it suggests nothing.
  func suggestEstimate() async {
    #if !APP_STORE
      guard estimate.isEmpty else { return }
      let model = model.settings.estimateModel
      estimateNote = "Asking Codex (\(model.rawValue)) for an estimate…"
      switch await self.model.suggestEstimate(for: record.title, model: model) {
      case .success(let range):
        if estimate.isEmpty { estimate = "\(range.min)-\(range.likely)-\(range.max)" }
        estimateNote = "Suggested by Codex \(model.rawValue). Edit it if you know better."
      case .failure(let error):
        estimateNote = "No estimate: \(error)"
      }
    #endif
  }

  func load() {
    title = record.title
    areaID = record.areaId
    projectID = record.projectId
    dropHiddenProject()
    // A date on the item's reminder means "available from", so Not before starts there.
    deferUntil = record.deferUntil ?? record.reminderDue ?? AppClock.now
    hasDefer = record.deferUntil != nil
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

  var areaProjects: [ProjectRecord] {
    model.projects.filter { $0.areaId == areaID && $0.status == .active }
  }

  func dropHiddenProject() {
    if !areaProjects.contains(where: { $0.id == projectID }) { projectID = nil }
  }

  /// A typo would otherwise save no estimate and clear the one the task had.
  var estimateIsInvalid: Bool {
    choice == .next && !estimate.trimmingCharacters(in: .whitespaces).isEmpty
      && parsedEstimate == nil
  }

  var parsedEstimate: EstimateRange? {
    let parts = estimate.split(separator: "-").compactMap {
      Int($0.trimmingCharacters(in: .whitespaces))
    }
    guard parts.count == 3, parts[0] <= parts[1], parts[1] <= parts[2] else { return nil }
    return EstimateRange(min: parts[0], likely: parts[1], max: parts[2])
  }

  func save() {
    if choice == .drop && model.isRoutine(record.id) {
      model.drop(record.id, source: .inbox)
      close()
      return
    }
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
