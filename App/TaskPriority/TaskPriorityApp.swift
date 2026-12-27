import SwiftUI
import TaskPriorityCore

/// Starts the menu-bar app, or an empty app while it hosts the in-process snapshot tests
/// (`App/TaskPriorityTests`), which set the clock and data folder and build their own model.
@main
enum AppEntry {
  static func main() {
    if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
      TestHostApp.main()
    } else {
      TaskPriorityApp.main()
    }
  }
}

struct TestHostApp: App {
  var body: some Scene {
    Settings { EmptyView() }
  }
}

/// The menu-bar app. Calendar access is read-only by design; the app never writes events.
struct TaskPriorityApp: App {
  @State private var model = AppModel()
  @State private var helpTopic: HelpTopic.ID? = .tutorial

  init() {
    if let name = LaunchOptions.appearance {
      NSApplication.shared.appearance = NSAppearance(named: name)
    }
  }

  var body: some Scene {
    MenuBarExtra {
      MenuContent(model: model, helpTopic: $helpTopic)
    } label: {
      MenuBarLabel(model: model)
        .modifier(LaunchWindowOpener(model: model, helpTopic: $helpTopic))
    }
    .menuBarExtraStyle(.window)
    Settings {
      SettingsView(model: model, tab: LaunchOptions.settingsTab ?? .general)
    }
    Window("Ritual", id: "ritual") {
      RitualWindow(model: model)
    }
    .windowResizability(.contentSize)
    Window("Set up Tsunneko", id: "onboarding") {
      OnboardingView(model: model, start: LaunchOptions.onboardingStep)
    }
    .windowResizability(.contentSize)
    Window("Tsunneko", id: "main") {
      MainWindow(model: model)
    }
    Window("Tsunneko Help", id: "help") {
      HelpView(selection: $helpTopic)
    }
  }
}

enum Pane: String, CaseIterable, Identifiable {
  case now = "Now"
  case today = "Today"
  case inbox = "Inbox"
  var id: String { rawValue }
}

struct MenuContent: View {
  @Bindable var model: AppModel
  @Binding var helpTopic: HelpTopic.ID?
  @State private var pane: Pane = LaunchOptions.pane ?? .now
  @Environment(\.openSettings) private var openSettings
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if model.fakeData != nil {
        FakeDataBadge()
      }
      if !model.hasAccess {
        Text("Tsunneko needs Reminders and Calendar access.")
        Button("Grant access") { Task { await model.start() } }
        Divider()
      }
      if model.hasAccess && model.needsOnboarding {
        HStack(spacing: 10) {
          SymbolTile(systemName: "sparkles", color: .blue)
          Text("Set up your areas, goals, lists and calendar.").font(.callout)
          Spacer()
          Button("Start") { show("onboarding") }
            .capsuleButton(prominent: true).controlSize(.small)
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
          .capsuleButton().controlSize(.small)
        }
        .padding(10)
        .group()
      }
      if let bubble = model.guideBubble {
        GuideBubbleRow(model: model, bubble: bubble) {
          UserDefaults.app.set(MainTab.achievements.rawValue, forKey: MainWindow.tabKey)
          show("main")
        }
      }
      if let prompt = model.estimatePrompt {
        EstimatePromptRow(model: model, prompt: prompt)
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
        // ⌘1 to ⌘3 switch panes.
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
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if let error = model.lastError {
        Text(error).font(.caption).foregroundStyle(.red).lineLimit(3)
      }
      HStack(spacing: 4) {
        Text(model.lastSyncSummary).font(.caption2).foregroundStyle(.secondaryText).lineLimit(1)
        Spacer()
        // The panel's controls share one glass capsule, like a toolbar group.
        HStack(spacing: 2) {
          Button {
            model.syncNow()
          } label: {
            Label("Sync now", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
              .frame(width: 26, height: 26).contentShape(.circle)
          }
          .buttonStyle(.borderless)
          .help("Sync now")
          Button {
            show("main")
          } label: {
            Label("Open the main window", systemImage: "macwindow").labelStyle(.iconOnly)
              .frame(width: 26, height: 26).contentShape(.circle)
          }
          .buttonStyle(.borderless)
          .help("Open the main window")
          Menu {
            Button("Tutorial for newcomers") { showHelp(.tutorial) }
            Button("Guide") { showHelp(.menu) }
            Button("Glossary") { showHelp(.glossary) }
          } label: {
            Label("Help", systemImage: "questionmark.circle").labelStyle(.iconOnly)
              .frame(width: 26, height: 26)
          }
          .menuStyle(.borderlessButton)
          .fixedSize()
          .help("Help")
          Button {
            NSApplication.shared.activate()
            openSettings()
            dismiss()
          } label: {
            Label("Settings", systemImage: "gearshape").labelStyle(.iconOnly)
              .frame(width: 26, height: 26).contentShape(.circle)
          }
          .buttonStyle(.borderless)
          .help("Settings")
          Button {
            NSApplication.shared.terminate(nil)
          } label: {
            Label("Quit", systemImage: "power").labelStyle(.iconOnly)
              .frame(width: 26, height: 26).contentShape(.circle)
          }
          .buttonStyle(.borderless)
          .help("Quit")
        }
        .padding(.horizontal, 4).padding(.vertical, 2)
        .glassEffect(.regular.interactive(), in: .capsule)
      }
      .foregroundStyle(.secondaryText)
      .padding(.leading, 6)
    }
    .padding(12)
    .frame(width: 480)
    .glassPanel()
    .animation(.easeInOut(duration: 0.2), value: model.guideBubble)
    .background(
      WindowOpenObserver(
        opened: {
          model.guideBubble = nil
          model.guideMenuOpened(inboxOpen: pane == .inbox)
        },
        closed: { model.guideMenuClosed() })
    )
    .onChange(of: pane) { model.inboxPaneOpen = pane == .inbox }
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
