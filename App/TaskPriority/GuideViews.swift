import AppKit
import SwiftUI
import TaskPriorityGuide

struct GuidePortrait: View {
  let pack: GuidePack
  var mood: GuideMood?

  var body: some View {
    Image(pack.image(mood))
      .resizable().scaledToFit()
      .frame(width: 88, height: 88)
      .accessibilityHidden(true)
  }
}

/// The guide's speech bubble, at the top of the menu. It goes away after 8 seconds, when closed,
/// or with Not today, which keeps that kind of remark quiet until tomorrow. Achievement bubbles
/// are meant to get a third button, See achievements, once the Achievements tab exists.
struct GuideBubbleRow: View {
  let model: AppModel
  let bubble: GuideBubble

  var body: some View {
    HStack(alignment: .top, spacing: 6) {
      if let pack = model.guidePack {
        GuidePortrait(pack: pack, mood: bubble.mood)
      }
      VStack(alignment: .leading, spacing: 6) {
        Text(verbatim: bubble.text)
          .font(.callout)
          .fixedSize(horizontal: false, vertical: true)
        Button("Not today") { model.guideMuteToday() }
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
    .padding(10)
    .group()
    .accessibilityElement(children: .combine)
    .task(id: bubble) {
      AccessibilityNotification.Announcement(bubble.text).post()
      try? await Task.sleep(for: .seconds(8))
      if model.guideBubble == bubble { model.guideBubble = nil }
    }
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
