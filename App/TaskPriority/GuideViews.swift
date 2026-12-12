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
/// or with Not today, which keeps that kind of remark quiet until tomorrow.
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
        Image(systemName: "xmark").frame(width: 20, height: 20).contentShape(.circle)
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

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      token.map(NotificationCenter.default.removeObserver)
      closeToken.map(NotificationCenter.default.removeObserver)
      guard let window else { return }
      closeToken = NotificationCenter.default.addObserver(
        forName: NSWindow.didResignKeyNotification, object: window, queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated { self?.closed() }
      }
      token = NotificationCenter.default.addObserver(
        forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated { self?.opened() }
      }
      if window.isKeyWindow { opened() }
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
