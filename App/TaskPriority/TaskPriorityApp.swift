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
      // Before DataSource reads TP_FAKE_DATA and TP_DATA_DIR.
      DataImport.restoreLaunchSettings()
      let data = DataSource.current.dataDirectory
      DataImport.applyStaged(in: data)
      #if !APP_STORE
        // Keeps a copy of the preferences next to the data, for the Mac App Store build's import.
        DataImport.exportPreferences(to: data)
        NotificationCenter.default.addObserver(
          forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { _ in DataImport.exportPreferences(to: data) }
      #endif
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
    MenuBarRoom.shared.start()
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
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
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
      HStack(spacing: 8) {
        TimelineView(.everyMinute) { context in
          Text(
            "\(context.now.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) · \(context.now.formatted(date: .omitted, time: .shortened))"
          )
          .font(.callout).foregroundStyle(.secondaryText).lineLimit(1)
        }
        Spacer(minLength: 0)
        Picker("", selection: $pane) {
          ForEach(Pane.allCases) { pane in
            Text(
              pane == .inbox && !model.inbox.isEmpty
                ? "Inbox (\(model.inbox.count))" : pane.rawValue
            )
            .tag(pane)
          }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .tint(Meridian.accent)
        .background {
          // ⌘1 to ⌘3 switch panes.
          ForEach(Array(Pane.allCases.enumerated()), id: \.offset) { index, item in
            Button("") { pane = item }
              .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
              .opacity(0)
          }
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
      CaptureField(model: model)
      if pane == .now { CaptureReceipt(model: model) { pane = .inbox } }
      FilingNotice(model: model)
      if let error = model.lastError {
        Text(error).font(.caption).foregroundStyle(Meridian.red).lineLimit(3)
      }
      Rectangle().fill(Meridian.line).frame(height: 1)
      HStack(spacing: 6) {
        Text(model.lastSyncSummary).font(.caption).foregroundStyle(.secondaryText).lineLimit(1)
          .help(model.lastSyncSummary)
        Spacer(minLength: 0)
        // The panel's controls share one glass capsule, like a toolbar group.
        HStack(spacing: 0) {
          Button("Weekly Review") {
            model.startRitual(.weeklyReview)
            show("ritual")
          }
          .padding(.horizontal, 7)
          Button("Goals") {
            UserDefaults.app.set(MainTab.goals.rawValue, forKey: MainWindow.tabKey)
            show("main")
          }
          .padding(.horizontal, 7)
          Button {
            show("main")
          } label: {
            Label("Open the main window", systemImage: "macwindow").labelStyle(.iconOnly)
              .frame(width: 26, height: 26).contentShape(.circle)
          }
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
          .menuIndicator(.hidden)
          .fixedSize()
          .help("Help")
          Menu {
            Button("Sync now") { model.syncNow() }
            Button("Settings…") {
              NSApplication.shared.activate()
              openSettings()
              dismiss()
            }
            Divider()
            Button("Quit Tsunneko") { NSApplication.shared.terminate(nil) }
          } label: {
            Text("More…")
          }
          .menuStyle(.borderlessButton)
          .menuIndicator(.hidden)
          .fixedSize()
          .padding(.horizontal, 7)
        }
        .buttonStyle(.borderless)
        .font(.callout.weight(.semibold))
        .foregroundStyle(Meridian.ink)
        .padding(.horizontal, 6).padding(.vertical, 3)
        .glassEffect(.regular.interactive(), in: .capsule)
        .fixedSize()
      }
    }
    .padding(16)
    .frame(width: 480)
    .meridianPanel()
    .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.guideBubble)
    .background(
      WindowOpenObserver(
        opened: {
          model.guideBubble = nil
          model.guideMenuOpened(inboxOpen: pane == .inbox)
        },
        closed: {
          model.guideMenuClosed()
          // Undo and the receipt belong to this opening.
          model.commitFiling()
          model.justCaptured = []
          model.undoableCapture = nil
        })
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
