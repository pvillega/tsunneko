import AppKit
import SwiftUI
import TaskPriorityCore
import TaskPriorityStore

/// The inbox (Q2) and the clarify flow (flow 2). The first item is filed in place
/// (`InboxFiling`); the rest wait below it, each with the full Clarify form.
struct InboxPane: View {
  let model: AppModel
  @State private var clarifying: UUID?

  var body: some View {
    let items = model.inbox
    if let id = clarifying, let record = items.first(where: { $0.id == id }) {
      ClarifyForm(model: model, record: record) { clarifying = nil }
    } else if let first = items.first {
      VStack(alignment: .leading, spacing: 8) {
        Eyebrow(text: String(localized: "Inbox · \(items.count) left"))
        InboxFiling(model: model, record: first) { clarifying = first.id }
          .id(first.id)
        let rest = items.dropFirst()
        if !rest.isEmpty {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(rest, id: \.id) { item in
              VStack(alignment: .leading, spacing: 2) {
                HStack {
                  Text(item.title).lineLimit(1)
                  Spacer()
                  Button("Clarify") { clarifying = item.id }.capsuleButton().controlSize(.small)
                }
                DuplicateHint(model: model, item: item)
              }
              .padding(.horizontal, 12).padding(.vertical, 6)
            }
          }
          .group()
        }
        DuplicateGroups(model: model)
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
          .padding(.top, 4)
        #endif
      }
    } else {
      Text("Inbox zero.").foregroundStyle(.secondaryText)
    }
  }
}

/// The first inbox item, filed in place as in the Margin design: reword it, choose where it
/// belongs, then **Next action**, **Someday** or **Waiting for**, each with Undo for a few
/// seconds. **Clarify…** opens the full form, for dates, an estimate, Done or Drop.
struct InboxFiling: View {
  /// An area's single actions, or one of its projects.
  struct Place: Hashable {
    var area: UUID
    var project: UUID?
  }

  let model: AppModel
  let record: TaskRecord
  let clarify: () -> Void
  @State private var title = ""
  @State private var place: Place?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(record.title).font(Meridian.title(22))
        .fixedSize(horizontal: false, vertical: true)
      DuplicateHint(model: model, item: record)
      TextField("Next action, verb first", text: $title)
        .textFieldStyle(.roundedBorder)
        .onSubmit { if canFileNext { file(.next) } }
      PlacePopUp(options: placeOptions, selection: $place).fixedSize()
      HStack(spacing: 6) {
        Button("Next action") { file(.next) }
          .capsuleButton(prominent: true)
          .disabled(!canFileNext)
          .help(place == nil ? "Choose where it belongs first." : "")
        Group {
          Button("Someday") { file(.someday) }
          Button("Waiting for") { file(.waiting(who: "", followUp: nil)) }
        }
        .capsuleButton()
        .disabled(trimmed.isEmpty)
        Spacer(minLength: 0)
        Button("Clarify…", action: clarify).capsuleButton()
      }
      .controlSize(.small)
    }
    .onAppear {
      title = record.title
      if let area = record.areaId {
        let project = projects(in: area).first { $0.id == record.projectId }?.id
        place = Place(area: area, project: project)
      }
    }
  }

  var trimmed: String { title.trimmingCharacters(in: .whitespaces) }
  var canFileNext: Bool { !trimmed.isEmpty && place != nil }

  /// "Belongs to…", then each area as a heading with its single actions and active projects.
  var placeOptions: [PlacePopUp.Option] {
    [.init(title: String(localized: "Belongs to…"), place: nil)]
      + model.areas.flatMap { area -> [PlacePopUp.Option] in
        [
          .init(title: area.name, place: nil, header: true),
          .init(
            title: String(localized: "\(area.name): single actions"), place: Place(area: area.id)),
        ]
          + projects(in: area.id).map {
            .init(title: $0.name, place: Place(area: area.id, project: $0.id))
          }
      }
  }

  func projects(in area: UUID) -> [ProjectRecord] {
    model.projects.filter { $0.areaId == area && $0.status == .active }
  }

  func file(_ outcome: Clarification.Outcome) {
    let answer = AppModel.answer(
      for: record, title: trimmed, outcome: outcome, areaID: place?.area,
      projectID: place == nil ? record.projectId : place?.project)
    model.file([(record.id, answer)], summary: Self.summary(outcome, place: place, model: model))
  }

  /// What the notice says after a filing: the choice and the list it goes to.
  static func summary(_ outcome: Clarification.Outcome, place: Place?, model: AppModel) -> String
  {
    switch outcome {
    case .someday: return String(localized: "Someday · Someday / Maybe")
    case .waiting: return String(localized: "Waiting for · Waiting For")
    default:
      let project = model.projects.first { $0.id == place?.project }?.name
      let area = model.areas.first { $0.id == place?.area }?.name
      return String(localized: "Next action · \(project ?? area ?? "")")
    }
  }
}

/// Where an inbox item belongs, as AppKit's pop-up button: a SwiftUI picker offers VoiceOver
/// only Show Menu, not Press, which the panel's accessibility audit flags.
struct PlacePopUp: NSViewRepresentable {
  struct Option {
    var title: String
    var place: InboxFiling.Place?
    var header = false
  }

  let options: [Option]
  @Binding var selection: InboxFiling.Place?

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> NSPopUpButton {
    let button = NSPopUpButton(frame: .zero, pullsDown: false)
    button.target = context.coordinator
    button.action = #selector(Coordinator.changed(_:))
    button.setAccessibilityLabel(String(localized: "Belongs to"))
    return button
  }

  func updateNSView(_ button: NSPopUpButton, context: Context) {
    context.coordinator.parent = self
    let menu = NSMenu()
    for option in options {
      menu.addItem(
        option.header
          ? .sectionHeader(title: option.title)
          : NSMenuItem(title: option.title, action: nil, keyEquivalent: ""))
    }
    button.menu = menu
    let index = options.firstIndex { !$0.header && $0.place == selection } ?? 0
    button.selectItem(at: index)
  }

  final class Coordinator: NSObject {
    var parent: PlacePopUp?

    @MainActor @objc func changed(_ sender: NSPopUpButton) {
      guard let parent, parent.options.indices.contains(sender.indexOfSelectedItem) else { return }
      parent.selection = parent.options[sender.indexOfSelectedItem].place
    }
  }
}

/// A likely duplicate flagged at capture, with **Merge** and **Keep both**.
struct DuplicateHint: View {
  let model: AppModel
  let item: TaskRecord

  var body: some View {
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
}

/// Under the capture field on Now: what was just captured, with **Someday**, **Clarify** (the
/// Inbox pane) and **Leave in Inbox**, as in the Margin design.
struct CaptureReceipt: View {
  let model: AppModel
  let clarify: () -> Void

  var body: some View {
    let items = model.inbox.filter { model.justCaptured.contains($0.id) }
    if !items.isEmpty {
      VStack(alignment: .leading, spacing: 6) {
        Eyebrow(text: String(localized: "Just captured"))
        ForEach(items, id: \.id) { item in
          Text(item.title).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        HStack(spacing: 6) {
          Button("Someday") {
            model.file(
              items.map { ($0.id, AppModel.answer(for: $0, outcome: .someday)) },
              summary: InboxFiling.summary(.someday, place: nil, model: model))
          }
          Button("Clarify", action: clarify)
          Button("Leave in Inbox") { model.justCaptured = [] }
        }
        .capsuleButton()
        .controlSize(.small)
      }
      .padding(.leading, 14)
      .overlay(alignment: .leading) { Rectangle().fill(Meridian.accent).frame(width: 2) }
    }
  }
}

/// The notice after a filing from the menu, with **Undo** while the write is held back, or after
/// a capture, with **Undo** for the same time.
struct FilingNotice: View {
  let model: AppModel

  var body: some View {
    if let filing = model.pendingFiling {
      notice(Text(filing.summary)) { model.undoFiling() }
    } else if model.undoableCapture != nil {
      notice(Text("Saved to Inbox")) { model.undoCapture() }
    }
  }

  func notice(_ text: Text, undo: @escaping () -> Void) -> some View {
    HStack(spacing: 8) {
      text.font(.callout).foregroundStyle(.secondaryText).lineLimit(1)
      Spacer(minLength: 0)
      Button("Undo", action: undo).capsuleButton().controlSize(.small)
    }
    .padding(.horizontal, 12).padding(.vertical, 6)
    .group()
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
