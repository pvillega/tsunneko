import SwiftUI
import TaskPriorityCore

/// The menu-bar app. Calendar access is read-only by design; the app never writes events.
@main
struct TaskPriorityApp: App {
  @State private var model = AppModel()
  @State private var helpTopic: HelpTopic.ID? = .tutorial

  var body: some Scene {
    MenuBarExtra {
      MenuContent(model: model, helpTopic: $helpTopic)
    } label: {
      MenuBarLabel(model: model)
    }
    .menuBarExtraStyle(.window)
    Settings {
      SettingsView(model: model)
    }
    Window("Ritual", id: "ritual") {
      RitualWindow(model: model)
    }
    .windowResizability(.contentSize)
    Window("Set up task-priority", id: "onboarding") {
      OnboardingView(model: model)
    }
    .windowResizability(.contentSize)
    Window("Projects board", id: "board") {
      BoardView(model: model)
    }
    Window("task-priority Help", id: "help") {
      HelpView(selection: $helpTopic)
    }
  }
}

enum Pane: String, CaseIterable, Identifiable {
  case now = "Now"
  case today = "Today"
  case inbox = "Inbox"
  case goals = "Goals"
  var id: String { rawValue }
}

struct MenuContent: View {
  @Bindable var model: AppModel
  @Binding var helpTopic: HelpTopic.ID?
  @State private var pane: Pane = .now
  @Environment(\.openSettings) private var openSettings
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if model.fakeData != nil {
        FakeDataBadge()
      }
      if !model.hasAccess {
        Text("task-priority needs Reminders and Calendar access.")
        Button("Grant access") { Task { await model.start() } }
        Divider()
      }
      if model.hasAccess && model.needsOnboarding {
        HStack(spacing: 10) {
          SymbolTile(systemName: "sparkles", color: .blue)
          Text("Set up your areas, goals, lists and calendar.").font(.callout)
          Spacer()
          Button("Start") { show("onboarding") }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.small)
        }
        .padding(10)
        .group()
      }
      if model.hasAccess && model.flaggedListCount > 0 {
        HStack(spacing: 10) {
          SymbolTile(systemName: "tray", color: .gray)
          Group {
            if model.flaggedListCount == 1 {
              Text("1 of your lists has nothing left to do.")
            } else {
              Text("\(model.flaggedListCount) of your lists have nothing left to do.")
            }
          }
          .font(.callout)
          Spacer()
          // Opens Settings, where the Lists tab reviews them.
          Button("Review") {
            NSApplication.shared.activate()
            openSettings()
            dismiss()
          }
          .buttonBorderShape(.capsule).controlSize(.small)
        }
        .padding(10)
        .group()
      }
      RitualBanners(model: model)
      CaptureField(model: model)
      Picker("", selection: $pane) {
        ForEach(Pane.allCases) { pane in
          Text(
            pane == .inbox && !model.inbox.isEmpty ? "Inbox (\(model.inbox.count))" : pane.rawValue
          )
          .tag(pane)
        }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .frame(maxWidth: .infinity)
      .background {
        // ⌘1 to ⌘4 switch panes.
        ForEach(Array(Pane.allCases.enumerated()), id: \.offset) { index, item in
          Button("") { pane = item }
            .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            .opacity(0)
        }
      }
      Group {
        switch pane {
        case .now: NowPane(model: model)
        case .today: TodayPane(model: model)
        case .inbox: InboxPane(model: model)
        case .goals: GoalsPane(model: model)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if let error = model.lastError {
        Text(error).font(.caption).foregroundStyle(.red).lineLimit(3)
      }
      HStack(spacing: 4) {
        Text(model.lastSyncSummary).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        Spacer()
        Button {
          model.syncNow()
        } label: {
          Label("Sync now", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
            .frame(width: 26, height: 26).contentShape(.circle)
        }
        .buttonStyle(.borderless)
        .help("Sync now")
        Menu {
          Button("Projects board") { show("board") }
          Button("Set up (onboarding)") { show("onboarding") }
          ForEach(AppModel.ritualKinds, id: \.self) { kind in
            Button(AppModel.ritualTitles[kind]!) {
              model.activeRitual = kind
              show("ritual")
            }
          }
        } label: {
          Image(systemName: "rectangle.3.group").frame(width: 26, height: 26)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Board and rituals")
        Menu {
          Button("Tutorial for newcomers") { showHelp(.tutorial) }
          Button("Guide") { showHelp(.menu) }
          Button("Glossary") { showHelp(.glossary) }
        } label: {
          Image(systemName: "questionmark.circle").frame(width: 26, height: 26)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Help")
        Button {
          NSApplication.shared.activate()
          openSettings()
          dismiss()
        } label: {
          Image(systemName: "gearshape").frame(width: 26, height: 26).contentShape(.circle)
        }
        .buttonStyle(.borderless)
        .help("Settings")
        Button {
          NSApplication.shared.terminate(nil)
        } label: {
          Image(systemName: "power").frame(width: 26, height: 26).contentShape(.circle)
        }
        .buttonStyle(.borderless)
        .help("Quit")
      }
      .foregroundStyle(.secondary)
      .padding(.leading, 6)
    }
    .padding(12)
    .frame(width: 400)
  }

  func showHelp(_ topic: HelpTopic.ID) {
    helpTopic = topic
    show("help")
  }

  func show(_ id: String) {
    NSApplication.shared.activate()
    openWindow(id: id)
    dismiss()
  }
}
