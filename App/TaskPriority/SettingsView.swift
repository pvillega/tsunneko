import SwiftUI
import TaskPriorityApple
import TaskPriorityCore
import TaskPriorityIntelligence
import TaskPriorityStore

struct SettingsView: View {
  @Bindable var model: AppModel

  var body: some View {
    TabView {
      GeneralSettings(model: model).tabItem { Label("General", systemImage: "gearshape") }
      AreasSettings(model: model).tabItem { Label("Areas & projects", systemImage: "square.stack") }
      ListsSettings(model: model).tabItem { Label("Lists", systemImage: "list.bullet") }
      LimitsSettings(model: model).tabItem { Label("Limits", systemImage: "gauge") }
      SnapshotSettings(model: model).tabItem {
        Label("Snapshots", systemImage: "clock.arrow.circlepath")
      }
      DataSettings(model: model).tabItem { Label("Data", systemImage: "externaldrive") }
    }
    .frame(width: 560, height: 460)
  }
}

private func minuteBinding(_ binding: Binding<Int>) -> Binding<Date> {
  Binding(
    get: {
      Calendar.current.date(
        byAdding: .minute, value: binding.wrappedValue, to: Calendar.current.startOfDay(for: Date())
      )!
    },
    set: {
      let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
      binding.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    })
}

private let weekdayNames = Calendar.current.shortWeekdaySymbols

struct GeneralSettings: View {
  @Bindable var model: AppModel

  var body: some View {
    Form {
      Section("Work hours") {
        HStack {
          ForEach(1...7, id: \.self) { day in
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
          ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
        }
        DatePicker(
          "Weekly Review time", selection: minuteBinding($model.settings.weeklyReviewMinute),
          displayedComponents: .hourAndMinute)
      }
      Section("Estimates and duplicates") {
        Picker("Codex model", selection: $model.settings.estimateModel) {
          Text("Sol, low effort").tag(CodexProvider.Model.solLow)
          Text("Terra, low effort").tag(CodexProvider.Model.terraLow)
        }
        Text(
          model.codexStatus
            + " Task titles are sent to OpenAI under your plan. Duplicates are also flagged on this Mac by Apple's on-device model when it is available."
        )
        .font(.caption).foregroundStyle(.secondary)
      }
      Section("Ritual reminders") {
        Text(
          "Reminders sends the ritual notifications; the app has none of its own. This creates a \"Rituals\" list with one repeating reminder per ritual at the times above."
        )
        .font(.caption).foregroundStyle(.secondary)
        Button("Create ritual reminders") { model.createRitualReminders() }
      }
      Section("Calendars that take over the Now view") {
        Text(
          "None selected means all calendars. Free, cancelled and declined events never take over."
        )
        .font(.caption).foregroundStyle(.secondary)
        ForEach(model.bridge.calendars(), id: \.id) { calendar in
          Toggle(
            "\(calendar.title) (\(calendar.source))",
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
  @State private var newArea = ""
  @State private var newKind = Area.Kind.work
  @State private var newProject = ""
  @State private var projectArea: UUID?

  var body: some View {
    Form {
      Section("Areas, with planned hours per week") {
        ForEach(model.areas, id: \.id) { area in
          HStack {
            Text(area.name)
            Text(area.kind.rawValue).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Stepper(
              "\(Int(area.weeklyHours)) h/week",
              value: Binding(
                get: { area.weeklyHours },
                set: {
                  var copy = area
                  copy.weeklyHours = $0
                  model.saveArea(copy)
                }), in: 0...80)
          }
        }
        HStack {
          TextField("New area", text: $newArea)
          Picker("", selection: $newKind) {
            Text("Work").tag(Area.Kind.work)
            Text("Personal").tag(Area.Kind.personal)
            Text("Free time").tag(Area.Kind.freeTime)
          }
          .labelsHidden()
          .fixedSize()
          Button("Add") {
            model.saveArea(
              AreaRecord(
                Area(name: newArea, kind: newKind, weeklyHours: newKind == .work ? 40 : 5),
                at: Date()))
            newArea = ""
          }
          .disabled(newArea.isEmpty)
        }
      }
      Section("Projects: share of the area's hours, and status") {
        ForEach(model.projects, id: \.id) { project in
          HStack {
            Text(project.name)
            Text(model.areas.first { $0.id == project.areaId }?.name ?? "")
              .font(.caption).foregroundStyle(.secondary)
            Spacer()
            Stepper(
              "\(Int(project.share * 100))%",
              value: Binding(
                get: { project.share },
                set: {
                  var copy = project
                  copy.share = $0
                  model.saveProject(copy)
                }), in: 0...1, step: 0.05)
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
              ProjectRecord(Project(name: newProject, areaID: area, share: 0.2), at: Date()))
            newProject = ""
          }
          .disabled(newProject.isEmpty || projectArea == nil)
        }
      }
    }
    .formStyle(.grouped)
  }
}

struct ListsSettings: View {
  let model: AppModel
  @State private var lists: [EventKitBridge.ListInfo] = []
  @State private var revision = 0

  var body: some View {
    Form {
      Section("Lists with a fixed role") {
        Text(
          "Each project gets its own list, and each area a \"Single actions\" list, when you first clarify into them. Someday and Waiting For need a list chosen here."
        )
        .font(.caption).foregroundStyle(.secondary)
        ForEach(SpecialLists.keys, id: \.key) { entry in
          Picker(
            entry.title,
            selection: Binding(
              get: {
                _ = revision
                return UserDefaults.standard.string(forKey: entry.key)
              },
              set: {
                UserDefaults.standard.set($0, forKey: entry.key)
                revision += 1
              })
          ) {
            Text("None").tag(String?.none)
            ForEach(lists, id: \.id) { Text("\($0.title) (\($0.source))").tag(Optional($0.id)) }
          }
        }
      }
    }
    .formStyle(.grouped)
    .onAppear { lists = model.bridge.reminderLists() }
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
        "Missions and goals per area", value: $model.settings.limits.missionsPerArea, range: 1...6,
        why:
          "Newport's Slow Productivity: do fewer things, so each gets real attention. One or two big commitments per area is his rule of thumb.",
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
      Stepper("\(title): \(value.wrappedValue)", value: value, in: range)
      Text(why).font(.caption).foregroundStyle(.secondary)
      Link(source, destination: link).font(.caption)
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
          "Restoring recreates reminders that were deleted since the snapshot. Existing reminders are not touched. Repeat rules cannot be restored."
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
        if let file = confirming { summary = model.restore(from: file) }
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
            "Repeat rules not restored for: \(summary.recurrenceDropped.joined(separator: ", "))."
          )
          .font(.caption).foregroundStyle(.orange)
        }
      }
    }
  }
}
