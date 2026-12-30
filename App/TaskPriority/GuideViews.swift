import AppKit
import SwiftUI
import TaskPriorityCore
import TaskPriorityGuide

/// The guide's still picture. Beside a bubble it bobs gently (3 points, every 3 seconds), the
/// still-picture motion of the floating-guide plan; Reduce Motion keeps it still.
struct GuidePortrait: View {
  let pack: GuidePack
  var mood: GuideMood?
  var bobs = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var up = false

  var body: some View {
    Image(pack.image(mood))
      .resizable().scaledToFit()
      .frame(width: 88, height: 88)
      .offset(y: bobs && !reduceMotion && up ? -3 : 0)
      .animation(
        bobs && !reduceMotion ? .easeInOut(duration: 1.5).repeatForever(autoreverses: true) : nil,
        value: up
      )
      .onAppear { up = true }
      .accessibilityHidden(true)
  }
}

/// The guide's speech bubble, at the top of the menu. It goes away after 8 seconds (15 for an
/// adoration line), when closed, or with Not today, which keeps that kind of remark quiet until
/// tomorrow. A bubble about an achievement shows the badge and its title under the line, and,
/// while achievements are on, See achievements, which opens their tab.
struct GuideBubbleRow: View {
  let model: AppModel
  let bubble: GuideBubble
  let seeAchievements: () -> Void

  var body: some View {
    HStack(alignment: .top, spacing: 6) {
      if let pack = model.guidePack {
        GuidePortrait(pack: pack, mood: bubble.mood, bobs: true)
      }
      VStack(alignment: .leading, spacing: 6) {
        Text(verbatim: bubble.text)
          .font(.callout)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("guideLine")
        if let earned = earnedBadge {
          HStack(spacing: 8) {
            Image("badge-\(earned.badge.id)-t\(earned.tier)")
              .resizable().interpolation(.high).scaledToFit()
              .frame(width: 48, height: 48)
              .accessibilityHidden(true)
            Text(LocalizedStringKey(earned.badge.title)).font(.callout.weight(.semibold))
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        HStack(spacing: 6) {
          Button("Not today") { model.guideMuteToday() }
          if earnedBadge != nil, model.settings.achievements {
            Button("See achievements", action: seeAchievements)
          }
        }
        .capsuleButton().controlSize(.small)
      }
      .frame(minHeight: 88)
      Spacer(minLength: 0)
      Button {
        model.guideBubble = nil
      } label: {
        Label("Close", systemImage: "xmark").labelStyle(.iconOnly)
          .frame(width: 20, height: 20).contentShape(.circle)
      }
      .buttonStyle(.borderless)
      .help("Close")
    }
    // The menu's stack would squeeze an achievement bubble's badge and buttons into the
    // portrait's height.
    .fixedSize(horizontal: false, vertical: true)
    .padding(10)
    .group()
    // The line, Not today, See achievements and Close are separate elements, so VoiceOver
    // reads the line and Space presses only the button it is on.
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text("Tsunneko says"))
    .task(id: bubble) {
      AccessibilityNotification.Announcement(bubble.text).post()
      try? await Task.sleep(for: .seconds(bubble.adoration ? 15 : 8))
      if model.guideBubble == bubble { model.guideBubble = nil }
    }
  }
}

extension GuideBubbleRow {
  /// The badge and tier an achievement bubble names, from its tier id (`<badge>-t<tier>`).
  var earnedBadge: (badge: AchievementBadge, tier: Int)? {
    guard bubble.trigger == .achievementUnlocked, let id = bubble.achievement,
      let split = id.range(of: "-t", options: .backwards),
      let tier = Int(id[split.upperBound...]),
      let badge = AchievementCatalog.badge(String(id[..<split.lowerBound]))
    else { return nil }
    return (badge, tier)
  }
}

/// After Done, when Settings › General asks for it: how long the task took against its estimate.
/// Ignoring it records nothing; it goes away after 20 seconds.
struct EstimatePromptRow: View {
  let model: AppModel
  let prompt: EstimatePrompt

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Compared with its estimate, “\(prompt.title)” took:")
        .font(.callout).lineLimit(2).fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 6) {
        Button("Shorter") { model.answerEstimate(.shorter) }
        Button("About right") { model.answerEstimate(.aboutRight) }
        Button("Longer") { model.answerEstimate(.longer) }
        Spacer(minLength: 0)
        Button {
          model.estimatePrompt = nil
        } label: {
          Label("Close", systemImage: "xmark").labelStyle(.iconOnly)
            .frame(width: 20, height: 20).contentShape(.circle)
        }
        .buttonStyle(.borderless)
        .help("Close")
      }
      .capsuleButton().controlSize(.small)
    }
    .padding(10)
    .group()
    .task(id: prompt.completionID) {
      try? await Task.sleep(for: .seconds(20))
      if model.estimatePrompt == prompt { model.estimatePrompt = nil }
    }
  }
}

/// Calls `opened` each time the window hosting it becomes key, which for the menu-bar window
/// means the menu was opened.
struct WindowOpenObserver: NSViewRepresentable {
  let opened: () -> Void
  var closed: () -> Void = {}

  final class ObserverView: NSView {
    var opened: () -> Void = {}
    var closed: () -> Void = {}
    private var token: NSObjectProtocol?
    private var closeToken: NSObjectProtocol?
    private var openings = 0

    /// Tells UI tests whether the window is key, and how many times it has become key, in its
    /// accessibility identifier, which VoiceOver doesn't read: `key 2`, then `inactive 2`. An
    /// inactive panel has grey controls and, since the guide speaks only when it opens, may lack
    /// the bubble, so tests wait for `key` before they act.
    private func mark(_ window: NSWindow) {
      window.setAccessibilityIdentifier("\(window.isKeyWindow ? "key" : "inactive") \(openings)")
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      token.map(NotificationCenter.default.removeObserver)
      closeToken.map(NotificationCenter.default.removeObserver)
      guard let window else { return }
      // The panel's window and its content have no title of their own; VoiceOver reads this.
      let name = String(localized: "Tsunneko")
      window.setAccessibilityLabel(name)
      window.contentView?.setAccessibilityLabel(name)
      closeToken = NotificationCenter.default.addObserver(
        forName: NSWindow.didResignKeyNotification, object: window, queue: .main
      ) { [weak self, weak window] _ in
        MainActor.assumeIsolated {
          window.map { self?.mark($0) }
          self?.closed()
        }
      }
      token = NotificationCenter.default.addObserver(
        forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
      ) { [weak self, weak window] _ in
        MainActor.assumeIsolated {
          self?.openings += 1
          window.map { self?.mark($0) }
          self?.opened()
        }
      }
      if window.isKeyWindow {
        openings += 1
        opened()
      }
      mark(window)
    }
  }

  func makeNSView(context: Context) -> ObserverView {
    let view = ObserverView()
    view.opened = opened
    view.closed = closed
    return view
  }

  func updateNSView(_ view: ObserverView, context: Context) {
    view.opened = opened
    view.closed = closed
  }
}
