import AppKit
import SwiftUI
import TaskPriorityCore

/// Launch switches for UI tests and screenshots, read only on fake data, like `TP_NOW`, so they
/// reach any screen without clicking through it:
///
/// - `TP_APPEARANCE=dark` or `light` sets the whole app's appearance, the menu-bar panel included.
/// - `TP_PANE=now`, `today` or `inbox` is the pane the panel shows when it first opens.
/// - `TP_OPEN` opens one window at launch, optionally at a given tab or step: `main` or
///   `main:<tab>` (`goals`, `board`, `someday`, `rituals`, `stats`, `achievements`), `settings`
///   or `settings:<tab>` (`general`, `areas`, `lists`, `limits`, `guide`, `snapshots`, `data`),
///   `onboarding` or `onboarding:<step>` (`areas`, `goals`, `lists`, `links`, `calendar`, `apply`),
///   `ritual:<kind>` (`dailyPlanning`, `shutdown`, `weeklyReview`, `annualReview`), and `help` or
///   `help:<topic>` (a `HelpTopic.ID`, such as `glossary`).
///
/// An unknown value stops the app, so a typo fails the test instead of showing the default screen.
enum LaunchOptions {
  enum Window {
    case main(MainTab?)
    case settings(SettingsTab?)
    case onboarding(OnboardingView.Step?)
    case ritual(Ritual.Kind)
    case help(HelpTopic.ID?)
  }

  static let appearance: NSAppearance.Name? = value("TP_APPEARANCE") {
    switch $0 {
    case "dark": .darkAqua
    case "light": .aqua
    default: nil
    }
  }

  static let pane: Pane? = value("TP_PANE") { name in
    Pane.allCases.first { $0.rawValue.lowercased() == name }
  }

  static let open: Window? = value("TP_OPEN") { text in
    let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
    let detail = parts.count > 1 ? parts[1] : nil
    func pick<T>(_ cases: [T]) -> T?? {
      guard let detail else { return .some(nil) }
      return cases.first { "\($0)" == detail }.map { .some($0) }
    }
    switch parts[0] {
    case "main": return pick(MainTab.allCases).map(Window.main)
    case "settings": return pick(SettingsTab.allCases).map(Window.settings)
    case "onboarding": return pick(OnboardingView.Step.allCases).map(Window.onboarding)
    case "ritual": return detail.flatMap(Ritual.Kind.init(rawValue:)).map(Window.ritual)
    case "help": return pick(HelpTopic.ID.allCases).map(Window.help)
    default: return nil
    }
  }

  static var settingsTab: SettingsTab? {
    if case .settings(let tab) = open { tab } else { nil }
  }
  static var onboardingStep: OnboardingView.Step? {
    if case .onboarding(let step) = open { step } else { nil }
  }

  /// The environment variable's value parsed by `parse`, or nil when it is unset or the app is on
  /// real data.
  private static func value<T>(_ name: String, _ parse: (String) -> T?) -> T? {
    guard DataSource.current == .fake, let text = ProcessInfo.processInfo.environment[name]
    else { return nil }
    guard let result = parse(text) else { fatalError("\(name) has an unknown value: \(text)") }
    return result
  }
}

/// Opens the window `TP_OPEN` names, once, when the menu-bar item first appears at launch.
struct LaunchWindowOpener: ViewModifier {
  let model: AppModel
  @Binding var helpTopic: HelpTopic.ID?
  @Environment(\.openWindow) private var openWindow
  @Environment(\.openSettings) private var openSettings
  @MainActor private static var opened = false

  func body(content: Content) -> some View {
    content.task {
      guard let window = LaunchOptions.open, !Self.opened else { return }
      Self.opened = true
      NSApplication.shared.activate()
      switch window {
      case .main(let tab):
        if let tab { UserDefaults.app.set(tab.rawValue, forKey: MainWindow.tabKey) }
        openWindow(id: "main")
      case .settings: openSettings()
      case .onboarding: openWindow(id: "onboarding")
      case .ritual(let kind):
        model.activeRitual = kind
        openWindow(id: "ritual")
      case .help(let topic):
        if let topic { helpTopic = topic }
        openWindow(id: "help")
      }
    }
  }
}
