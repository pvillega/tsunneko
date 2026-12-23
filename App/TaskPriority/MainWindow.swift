import SwiftUI
import TaskPriorityCore
import TaskPriorityStore

/// The main window, opened from the button at the bottom of the menu: a normal, resizable window
/// with a tab for each section that needs more room than the menu has. Goals live only here.
struct MainWindow: View {
  let model: AppModel
  /// The preference that keeps the selected tab, which `TP_OPEN=main:<tab>` sets (`LaunchOptions`).
  static let tabKey = "mainWindow.tab"
  @AppStorage(tabKey, store: .app) private var tab = MainTab.goals

  var body: some View {
    NavigationSplitView {
      List(selection: Binding($tab)) {
        Label("Goals", systemImage: "flag").tag(MainTab.goals)
        Label("Projects board", systemImage: "rectangle.split.3x1").tag(MainTab.board)
        Label("Someday", systemImage: "moon.zzz").tag(MainTab.someday)
        Label("Rituals", systemImage: "arrow.trianglehead.2.clockwise").tag(MainTab.rituals)
        Label("Stats", systemImage: "chart.bar.xaxis").tag(MainTab.stats)
        if model.settings.achievements {
          Label("Achievements", systemImage: "medal").tag(MainTab.achievements)
        }
      }
      .navigationSplitViewColumnWidth(min: 180, ideal: 200)
    } detail: {
      Group {
        // With achievements off their tab isn't there, so the window shows Goals instead.
        switch tab == .achievements && !model.settings.achievements ? .goals : tab {
        case .goals: page { GoalsPane(model: model) }.navigationTitle("Goals")
        case .board: BoardView(model: model).navigationTitle("Projects board")
        case .someday: page { SomedayLists(model: model) }.navigationTitle("Someday")
        case .rituals: page { RitualsList(model: model) }.navigationTitle("Rituals")
        case .stats: page { StatsPane(model: model) }.navigationTitle("Stats")
        case .achievements:
          page { AchievementsPane(model: model) }.navigationTitle("Achievements")
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .windowPage()
    }
    .frame(minWidth: 820, minHeight: 520)
  }

  /// A scrolling page. The margins are inside the scroll view, so content scrolls under the
  /// toolbar to the window's edges and focus rings at the edge are not cut off.
  func page(@ViewBuilder _ content: () -> some View) -> some View {
    ScrollView {
      content()
        .frame(maxWidth: 760, alignment: .topLeading)
        .padding(.horizontal, 28).padding(.vertical, 20)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
  }
}

enum MainTab: String, CaseIterable {
  case goals, board, someday, rituals, stats, achievements
}

/// Someday projects and Someday / Maybe items, with the actions that bring them back. Shown in the
/// main window's Someday tab and in the Weekly Review's Get creative step.
struct SomedayLists: View {
  let model: AppModel

  var body: some View {
    VStack(alignment: .leading, spacing: 24) {
      RitualSection("Someday projects", systemImage: "folder") {
        let projects = model.projects.filter { $0.status == .someday }
        if projects.isEmpty { Text("None.").foregroundStyle(.secondary) }
        ForEach(projects, id: \.id) { project in
          RitualRow(title: Text(project.name)) {
            AreaTile(model: model, areaID: project.areaId)
          } trailing: {
            Button("Activate") {
              var copy = project
              copy.status = .active
              model.saveProject(copy)
            }
          }
        }
      }
      RitualSection("Someday / Maybe", systemImage: "sparkle") {
        if model.someday.isEmpty { Text("Nothing.").foregroundStyle(.secondary) }
        ForEach(model.someday, id: \.id) { item in
          RitualRow(title: Text(item.title)) {
            TaskIcon(systemName: "lightbulb", color: .yellow)
          } trailing: {
            Button("Make it a next action") { model.setStatus(item.id, .next) }
              .disabled(item.areaId == nil)
          }
        }
      }
    }
  }
}

/// The four rituals and setup, each with a button that opens it.
struct RitualsList: View {
  let model: AppModel
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Open any ritual at any time, not only when its banner shows.").helperText()
      VStack(spacing: 0) {
        ForEach(Array(AppModel.ritualKinds.enumerated()), id: \.element) { index, kind in
          if index > 0 { Divider().padding(.leading, 54) }
          row(
            LocalizedStringKey(AppModel.ritualTitles[kind]!), symbol: kind.symbol, action: "Start"
          ) {
            model.activeRitual = kind
            openWindow(id: "ritual")
          }
        }
      }
      .group()
      VStack(spacing: 0) {
        row("Set up (onboarding)", symbol: "sparkles", color: .gray, action: "Open") {
          openWindow(id: "onboarding")
        }
      }
      .group()
      .padding(.top, 12)
    }
  }

  func row(
    _ title: LocalizedStringKey, symbol: String, color: Color = .blue, action: LocalizedStringKey,
    perform: @escaping () -> Void
  ) -> some View {
    HStack(spacing: 12) {
      SymbolTile(systemName: symbol, color: color, size: 30)
      Text(title)
      Spacer()
      Button(action, action: perform)
        .buttonStyle(.bordered).buttonBorderShape(.capsule)
    }
    .padding(.horizontal, 14).padding(.vertical, 10)
  }
}
