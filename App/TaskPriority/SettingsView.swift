import SwiftUI
import TaskPriorityApple
import TaskPriorityCore
import TaskPriorityGuide
import TaskPriorityIntelligence
import TaskPriorityStore
#if !APP_STORE
  import TaskPriorityCodex
#endif

struct SettingsView: View {
  @Bindable var model: AppModel
  @State private var tab: SettingsTab

  init(model: AppModel, tab: SettingsTab = .general) {
    _model = Bindable(model)
    _tab = State(initialValue: tab)
  }

  var body: some View {
    TabView(selection: $tab) {
      GeneralSettings(model: model).tabItem { Label("General", systemImage: "gearshape") }
        .tag(SettingsTab.general)
      AreasSettings(model: model).tabItem { Label("Areas & projects", systemImage: "square.stack") }
        .tag(SettingsTab.areas)
      ListsSettings(model: model).tabItem { Label("Lists", systemImage: "list.bullet") }
        .tag(SettingsTab.lists)
      LimitsSettings(model: model).tabItem { Label("Limits", systemImage: "gauge") }
        .tag(SettingsTab.limits)
      GuideSettingsTab(model: model).tabItem { Label("Guide", systemImage: "cat") }
        .tag(SettingsTab.guide)
      SnapshotSettings(model: model).tabItem {
        Label("Snapshots", systemImage: "clock.arrow.circlepath")
      }
      .tag(SettingsTab.snapshots)
      DataSettings(model: model).tabItem { Label("Data", systemImage: "externaldrive") }
        .tag(SettingsTab.data)
    }
    // Wide enough for the list-role editor, which it shares with onboarding.
    .frame(width: 760, height: 560)
  }
}

enum SettingsTab: CaseIterable {
  case general, areas, lists, limits, guide, snapshots, data
}

private func minuteBinding(_ binding: Binding<Int>) -> Binding<Date> {
  Binding(
    get: {
      // By the clock, so a daylight-saving day still shows 9:00 for 540.
      Calendar.current.date(atMinute: binding.wrappedValue, of: AppClock.now)!
    },
    set: {
      let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
      binding.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    })
}

private let weekdayNames = Calendar.current.shortWeekdaySymbols

struct GeneralSettings: View {
  @Bindable var model: AppModel
  @AppStorage(MenuBarCountdown.enabledKey, store: .app) private var countdown = false
  @AppStorage(MenuBarCountdown.leadKey, store: .app) private var countdownLead = 60
  @AppStorage(MenuBarTitle.enabledKey, store: .app) private var nowTitle = true
  @AppStorage(MenuBarRoom.enabledKey, store: .app) private var fitTitle = false
  private let room = MenuBarRoom.shared
  @AppStorage(AppModel.estimateTapKey, store: .app) private var estimateTap = false

  var body: some View {
    Form {
      Section("Menu bar") {
        Toggle(isOn: $countdown) {
          Text("Show countdown in the menu bar")
          Text(
            "The icon shows the minutes until your next commitment, or until it is time to leave for it."
          )
        }
        Picker("Start counting down", selection: $countdownLead) {
          ForEach(MenuBarCountdown.leads, id: \.self) { Text("\($0) min before").tag($0) }
        }
        .disabled(!countdown)
        Toggle(isOn: $nowTitle) {
          Text("Show the Now task in the menu bar")
          Text(
            "Next to the icon: the task Now shows, or the commitment that takes over. A long title rotates through its parts."
          )
        }
        Toggle(isOn: $fitTitle) {
          Text("Hide the title when the menu bar is full")
          Text(
            "Shows the icon alone while the front app's menus leave no room, instead of letting macOS hide Tsunneko behind «. Needs Accessibility permission to see how much room there is."
          )
        }
        .disabled(!nowTitle)
        .onChange(of: fitTitle) { _, on in
          if on, !room.trusted { room.requestPermission() }
          room.measure()
        }
        if fitTitle, !room.trusted {
          HStack {
            Text(
              "Allow Tsunneko in Privacy & Security › Accessibility. Until then the title shows as before."
            )
            .font(.callout).foregroundStyle(.secondary)
            Spacer()
            Button("Open Accessibility Settings") {
              NSWorkspace.shared.open(
                URL(
                  string:
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
              )
            }
          }
        }
      }
      Section("Work hours") {
        HStack {
          ForEach(AppSettings.weekdaysInOrder, id: \.self) { day in
            Toggle(
              weekdayNames[day - 1],
              isOn: Binding(
                get: { model.settings.workDays.contains(day) },
                set: { on in
                  if on {
                    model.settings.workDays.insert(day)
                  } else {
                    model.settings.workDays.remove(day)
                  }
                })
            )
            .toggleStyle(.button)
          }
        }
        DatePicker(
          "Start", selection: minuteBinding($model.settings.workStartMinute),
          displayedComponents: .hourAndMinute)
        DatePicker(
          "End", selection: minuteBinding($model.settings.workEndMinute),
          displayedComponents: .hourAndMinute)
      }
      Section("Rituals") {
        DatePicker(
          "Daily planning", selection: minuteBinding($model.settings.dailyPlanningMinute),
          displayedComponents: .hourAndMinute)
        DatePicker(
          "Shutdown", selection: minuteBinding($model.settings.shutdownMinute),
          displayedComponents: .hourAndMinute)
        Picker("Weekly Review day", selection: $model.settings.weeklyReviewWeekday) {
          ForEach(AppSettings.weekdaysInOrder, id: \.self) {
            Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0)
          }
        }
        DatePicker(
          "Weekly Review time", selection: minuteBinding($model.settings.weeklyReviewMinute),
          displayedComponents: .hourAndMinute)
        HStack {
          Picker("Annual Review", selection: $model.settings.annualReview.month) {
            ForEach(1...12, id: \.self) {
              Text(Calendar.current.monthSymbols[$0 - 1]).tag($0)
            }
          }
          NumberField(
            Text("Annual Review day"), value: $model.settings.annualReview.day, in: 1...31, step: 1, format: .number)
        }
        Text(
          "Goals' \"This year\" runs until this date. 1 January unless you change it; a birthday or the start of a season works too."
        )
        .font(.caption).foregroundStyle(.secondary)
      }
      Section("Estimates and duplicates") {
        Toggle(isOn: $estimateTap) {
          Text("Ask how long a task took after Done")
          Text(
            "After you mark a task with an estimate Done, answer Shorter, About right or Longer, or ignore it. Stats show how your estimates compare."
          )
        }
        #if APP_STORE
          Text(
            "Duplicates are flagged on this Mac by Apple's on-device model when it is available. Nothing is sent anywhere."
          )
          .font(.caption).foregroundStyle(.secondary)
        #else
          Picker("Codex model", selection: $model.settings.estimateModel) {
            Text("Sol, low effort").tag(CodexProvider.Model.solLow)
            Text("Terra, low effort").tag(CodexProvider.Model.terraLow)
          }
          Text(
            model.codexStatus
              + " Task titles are sent to OpenAI under your plan. Duplicates are also flagged on this Mac by Apple's on-device model when it is available."
          )
          .font(.caption).foregroundStyle(.secondary)
        #endif
      }
      Section("Achievements") {
        Toggle(isOn: $model.settings.achievements) {
          Text("Earn achievements")
          Text(
            "Badges for rituals, tasks, projects and goals, in the main window's Achievements tab, each with the date you earned it. The guide may mention a new one. Turning this off hides them and stops earning new ones; the ones you have stay, and turning it back on adds what you earned meanwhile, without announcing it."
          )
        }
      }
      Section("Ritual reminders") {
        Text(
          "Reminders sends the ritual notifications; the app has none of its own. This creates a \"Rituals\" list with one repeating reminder per weekly or daily ritual at the times above. The Annual Review gets no reminder yet; its banner stays for two weeks."
        )
        .font(.caption).foregroundStyle(.secondary)
        Button("Create ritual reminders") { model.createRitualReminders() }
      }
      Section("Calendars that take over the Now view") {
        Text(
          "None selected means all calendars. Free, cancelled and declined events never take over."
        )
        .font(.caption).foregroundStyle(.secondary)
        let calendars = model.bridge.calendars()
        let names = calendars.displayNames
        ForEach(calendars, id: \.id) { calendar in
          Toggle(
            names[calendar.id] ?? calendar.title,
            isOn: Binding(
              get: { model.settings.commitmentCalendarIDs.contains(calendar.id) },
              set: { on in
                if on {
                  model.settings.commitmentCalendarIDs.insert(calendar.id)
                } else {
                  model.settings.commitmentCalendarIDs.remove(calendar.id)
                }
              }))
        }
      }
    }
    .formStyle(.grouped)
  }
}

struct AreasSettings: View {
  let model: AppModel
  @State private var newProject = ""
  @State private var projectArea: UUID?

  var body: some View {
    Form {
      AreasEditor(model: model)
      Section("Projects: share of the area's hours, goal and status") {
        ForEach(model.projects, id: \.id) { project in
          HStack {
            Text(project.name)
            Text(model.areas.first { $0.id == project.areaId }?.name ?? "")
              .font(.caption).foregroundStyle(.secondary)
            Spacer()
            NumberField(
              Text("Share of \(project.name)"),
              value: Binding(
                get: { Int((project.share * 100).rounded()) },
                set: {
                  var copy = project
                  copy.share = Double($0) / 100
                  model.saveProject(copy)
                }), in: 0...100, step: 5, format: .number, unit: "%")
            GoalPicker(model: model, project: project)
            Picker(
              "",
              selection: Binding(
                get: { project.status },
                set: {
                  var copy = project
                  copy.status = $0
                  model.saveProject(copy)
                })
            ) {
              Text("Active").tag(Project.Status.active)
              Text("Someday").tag(Project.Status.someday)
              Text("Done").tag(Project.Status.done)
            }
            .labelsHidden()
            .fixedSize()
          }
        }
        HStack {
          TextField("New project", text: $newProject)
          Picker("", selection: $projectArea) {
            Text("Area…").tag(UUID?.none)
            ForEach(model.areas, id: \.id) { Text($0.name).tag(Optional($0.id)) }
          }
          .labelsHidden()
          .fixedSize()
          Button("Add") {
            guard let area = projectArea else { return }
            model.saveProject(
              ProjectRecord(
                Project(name: newProject, areaID: area, share: model.settings.newProjectShare),
                at: AppClock.now))
            newProject = ""
          }
          .disabled(newProject.isEmpty || projectArea == nil)
        }
        HStack {
          Text("Share for new projects, here and in onboarding")
          Spacer()
          NumberField(
            Text("Share for new projects"),
            value: Binding(
              get: { Int((model.settings.newProjectShare * 100).rounded()) },
              set: { model.settings.newProjectSharePercent = $0 }),
            in: 0...100, step: 5, format: .number, unit: "%")
        }
      }
    }
    .formStyle(.grouped)
  }
}

/// The same list-role editor as onboarding. Each change applies at once for that list, with a
/// snapshot first and a sync after, as onboarding's Apply does for all of them.
struct ListsSettings: View {
  let model: AppModel
  @State private var choices: [String: AppModel.ListChoice] = [:]
  @State private var asNext = true
  @State private var applying = false
  @State private var result: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ListRolesEditor(model: model, choices: $choices, asNext: $asNext) { apply($0) }
        .disabled(applying)
      if let result { Text(result).font(.caption).foregroundStyle(.secondary) }
      UnusedListsReview(model: model)
    }
    .padding(20)
    .onAppear { choices = model.savedListChoices }
    .onChange(of: choices) {
      // Only lists whose role differs from the saved one; a new project waits for its area and
      // the Create project button.
      let saved = model.savedListChoices
      for (listID, choice) in choices where (saved[listID] ?? .notUsed) != choice {
        if case .newProject = choice { continue }
        apply(listID)
      }
    }
  }

  func apply(_ listID: String) {
    guard !applying, let choice = choices[listID] else { return }
    applying = true
    Task {
      result = await model.applyOnboarding([listID: choice], asNext: asNext)
      // Keep other lists' unfinished "New project…" choices, which wait for Create project.
      let pending = choices.filter {
        if case .newProject = $0.value { $0.key != listID } else { false }
      }
      choices = model.savedListChoices.merging(pending) { $1 }
      applying = false
    }
  }
}

/// Q16 defaults with why each exists and where it comes from (C29). The app warns; it never blocks.
struct LimitsSettings: View {
  @Bindable var model: AppModel

  static let newport = URL(
    string:
      "https://knowledge.wharton.upenn.edu/article/impact-vs-time-a-leaders-guide-to-slow-productivity/"
  )!
  static let burkeman = URL(
    string: "https://ideas.ted.com/10-ways-to-get-the-most-out-of-your-time-on-this-planet")!
  static let kanban = URL(string: "https://www.personalkanban.com/pk/primers/personal-kanban-101/")!

  var body: some View {
    Form {
      limit(
        "Goals per area", value: $model.settings.limits.goalsPerArea, range: 1...6,
        why:
          "Newport's Slow Productivity: do fewer things, so each gets real attention. One or two big commitments (he calls them missions) per area is his rule of thumb. Counts active This year and Next two years goals; Long term goals do not count.",
        link: Self.newport, source: "Cal Newport, Slow Productivity")
      limit(
        "Active work projects", value: $model.settings.limits.activeWorkProjects, range: 1...12,
        why:
          "A work-in-progress limit. Starting more than you can move forward makes everything slower and keeps the rest waiting.",
        link: Self.kanban, source: "Personal Kanban: limit your WIP")
      limit(
        "Active personal projects", value: $model.settings.limits.activePersonalProjects,
        range: 1...12,
        why:
          "Burkeman's advice to keep a fixed, small number of things in progress and let the rest wait openly. Free time is protected, not limited.",
        link: Self.burkeman, source: "Oliver Burkeman, Four Thousand Weeks")
      limit(
        "Tasks in today's plan", value: $model.settings.limits.tasksInDailyPlan, range: 1...12,
        why:
          "A short daily list you can finish beats a long one you can't. Unfinished lists breed the urgency effect.",
        link: Self.burkeman, source: "Oliver Burkeman, Four Thousand Weeks")
      Section("Planned hours") {
        Text(
          "Capacity is your configured hours minus busy calendar time. The app turns amber above 85% and red above 100% (the planning fallacy: estimates run short)."
        )
        .font(.caption).foregroundStyle(.secondary)
      }
    }
    .formStyle(.grouped)
  }

  func limit(
    _ title: String, value: Binding<Int>, range: ClosedRange<Int>, why: String, link: URL,
    source: String
  ) -> some View {
    Section {
      HStack {
        Text(title)
        Spacer()
        NumberField(Text(title), value: value, in: range, step: 1, format: .number)
      }
      Text(why).font(.caption).foregroundStyle(.secondary)
      Link(source, destination: link).font(.caption)
    }
  }
}

/// Settings tab for the guide: which mascot (or Off), how much it talks, and when the inbox
/// counts as too full.
struct GuideSettingsTab: View {
  @Bindable var model: AppModel

  var body: some View {
    Form {
      Section {
        Picker(selection: $model.settings.guidePackID) {
          ForEach(GuidePack.Theme.allCases, id: \.self) { theme in
            let packs = AppModel.guidePacks.filter { $0.theme == theme }
            if !packs.isEmpty {
              Section {
                if theme == .seasonal {
                  // Hundreds of outfits: one submenu per guide, named after the guide.
                  ForEach(GuidePack.outfitsByGuide(AppModel.guidePacks), id: \.guide.id) { group in
                    Picker(selection: $model.settings.guidePackID) {
                      ForEach(group.outfits) { pack in
                        Text(verbatim: pack.name).tag(String?.some(pack.id))
                      }
                    } label: {
                      Text(verbatim: group.guide.name)
                    }
                    .pickerStyle(.menu)
                  }
                } else {
                  ForEach(packs) { pack in
                    Text(verbatim: pack.name).tag(String?.some(pack.id))
                  }
                }
              } header: {
                themeName(theme)
              }
            }
          }
          Divider()
          Text("Off").tag(String?.some(""))
        } label: {
          Text("Guide")
        } currentValueLabel: {
          if let pack = model.guidePack { Text(verbatim: pack.name) } else { Text("Off") }
        }
        .onAppear {
          if model.settings.guidePackID == nil {
            model.settings.guidePackID = AppModel.guidePacks.first?.id
          }
        }
        if let pack = model.guidePack {
          HStack(spacing: 12) {
            GuidePortrait(pack: pack)
            Text(verbatim: pack.tone).font(.caption).foregroundStyle(.secondary)
          }
        }
        Text(
          "The guide speaks only while the menu is open, at most once each time you open it, and reacts when you mark a task Done."
        )
        .font(.caption).foregroundStyle(.secondary)
      }
      if model.guidePack != nil {
        Section("How much it talks") {
          Picker("How much it talks", selection: $model.settings.guide.chattiness) {
            Text("Quiet").tag(GuideChattiness.quiet)
            Text("Normal").tag(GuideChattiness.normal)
            Text("Chatty").tag(GuideChattiness.chatty)
          }
          .pickerStyle(.segmented)
          .labelsHidden()
          Text(
            "Quiet only reacts to tasks you mark Done. Normal says at most 6 things an hour and 15 a day; Chatty twice that."
          )
          .font(.caption).foregroundStyle(.secondary)
        }
        Section("Inbox") {
          HStack {
            Text("Remind me at")
            Spacer()
            NumberField(
              Text("Remind me at"), value: $model.settings.guide.inboxItems, in: 1...99, step: 1, format: .number,
              unit: "items")
          }
          HStack {
            Text("or when the oldest item is older than")
            Spacer()
            NumberField(
              Text("Oldest item older than"), value: $model.settings.guide.inboxDays, in: 1...30, step: 1, format: .number,
              unit: "days")
          }
        }
      }
    }
    .formStyle(.grouped)
  }

  private func themeName(_ theme: GuidePack.Theme) -> Text {
    switch theme {
    case .classic: Text("Classic")
    case .colour: Text("Colour")
    case .seasonal: Text("Seasonal")
    case .animal: Text("Animals")
    }
  }
}

/// Settings tab listing snapshots, with the restore drill (C25). The result of the last restore
/// stays at the top until the next one.
struct SnapshotSettings: View {
  let model: AppModel
  @State private var files: [URL] = []
  @State private var summary: RestoreSummary?
  @State private var confirming: URL?

  var body: some View {
    Form {
      if let summary { Section("Last restore") { RestoreSummaryView(summary: summary) } }
      Section("Reminder snapshots (newest first, last 10 kept)") {
        ForEach(files, id: \.self) { file in
          HStack {
            Text(file.lastPathComponent).font(.callout.monospaced())
            Spacer()
            Button("Restore missing…") { confirming = file }
          }
        }
        if files.isEmpty { Text("No snapshots yet.").foregroundStyle(.secondary) }
        Text(
          "Restoring recreates reminders that were deleted since the snapshot. Existing reminders are not touched."
        )
        .font(.caption).foregroundStyle(.secondary)
      }
    }
    .formStyle(.grouped)
    .onAppear { files = (try? model.sync.snapshots.files()) ?? [] }
    .confirmationDialog(
      "Recreate reminders missing since this snapshot?",
      isPresented: Binding(
        get: { confirming != nil }, set: { if !$0 { confirming = nil } })
    ) {
      Button("Restore") {
        if let file = confirming { Task { summary = await model.restore(from: file) } }
        confirming = nil
      }
    }
  }
}

struct RestoreSummaryView: View {
  let summary: RestoreSummary

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if let error = summary.error {
        Label("Restore from \(summary.snapshot) failed: \(error)", systemImage: "xmark.octagon")
          .foregroundStyle(.red)
      } else if summary.restored.isEmpty {
        Label(
          "Nothing restored: no reminder from \(summary.snapshot) is missing.",
          systemImage: "checkmark.circle")
      } else {
        let count = summary.restored.count
        Label(
          "Recreated \(count) \(count == 1 ? "reminder" : "reminders") from \(summary.snapshot):",
          systemImage: "checkmark.circle.fill"
        )
        .foregroundStyle(.green)
        ForEach(Array(summary.restored.enumerated()), id: \.offset) { _, item in
          HStack {
            Text(item.title)
            Spacer()
            Text(item.list).foregroundStyle(.secondary)
          }
          .font(.callout)
        }
        if !summary.listsCreated.isEmpty {
          Text("New lists: \(summary.listsCreated.joined(separator: ", ")).").font(.caption)
        }
        if !summary.recurrenceDropped.isEmpty {
          Text(
            "Repeat rules not restored (unreadable rule or no due date) for: \(summary.recurrenceDropped.joined(separator: ", "))."
          )
          .font(.caption).foregroundStyle(.orange)
        }
      }
    }
  }
}
