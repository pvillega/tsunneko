import AppKit
import ApplicationServices
import Observation

/// How much room the menu bar has for the Now title, so a crowded bar shows the icon alone
/// instead of pushing the whole item behind macOS's overflow button (plan §7 step 15).
///
/// macOS has no API that says how much room the status items have. With Accessibility
/// permission the app can see where the front app's last menu ends and where every status item
/// sits: macOS 27 draws them in MenuBarAgent, which lists only its own items, so each app's
/// items are read from that app. Items left of this one slide when it changes width, so the
/// empty room is measured together with this item's width at the time, and `titleFits` works out
/// the room for the width it asks about. It is measured only while the setting is on, the
/// permission is granted and another app is in front; otherwise `free` is nil and the title
/// shows as before.
@MainActor @Observable final class MenuBarRoom {
  static let enabledKey = "menuBar.fitTitle"
  static let shared = MenuBarRoom()

  /// The empty room between the front app's menus and the leftmost status item, and this
  /// item's width when it was measured.
  private(set) var free: (room: CGFloat, ownWidth: CGFloat)?
  /// Whether macOS lets the app read other apps' menus.
  private(set) var trusted = AXIsProcessTrusted()

  /// Empty room kept between the menus and the status items while the title shows.
  static let margin: CGFloat = 16
  /// Extra room a hidden title needs before it comes back, so it doesn't flicker at the edge.
  static let comeBack: CGFloat = 24

  @ObservationIgnored private var titleHidden = false
  @ObservationIgnored private var timer: Timer?
  @ObservationIgnored private var token: NSObjectProtocol?

  /// Measures now, again whenever another app comes to the front, and every 3 seconds.
  func start() {
    guard timer == nil else { return }
    token = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.measure() }
      // The app that just came to the front may not have its menus in the bar yet.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        MainActor.assumeIsolated { self?.measure() }
      }
    }
    timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.measure() }
    }
    measure()
  }

  /// Whether the item fits when it is `width` points wide with the title. Always true until the
  /// room is known.
  func titleFits(width: CGFloat) -> Bool {
    guard let free else {
      titleHidden = false
      return true
    }
    // Every item left of this one moves by the difference in width, so the room shrinks by it.
    let room = free.room + free.ownWidth - width
    titleHidden = room < Self.margin + (titleHidden ? Self.comeBack : 0)
    return !titleHidden
  }

  /// Shows macOS's prompt to allow Accessibility; it adds the app to the list in System Settings.
  func requestPermission() {
    let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
    trusted = AXIsProcessTrustedWithOptions(options)
  }

  func measure() {
    let isTrusted = AXIsProcessTrusted()
    if trusted != isTrusted { trusted = isTrusted }
    guard UserDefaults.app.bool(forKey: Self.enabledKey), isTrusted else {
      if free != nil { free = nil }
      return
    }
    // While the menu is open Tsunneko may be in front; its own menus say nothing about the bar.
    let own = ProcessInfo.processInfo.processIdentifier
    guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != own,
      let end = Self.menusEnd(front.processIdentifier), let item = Self.ownItem()
    else { return }
    let others = Self.statusItems(excluding: own)
    // While macOS hides any item behind «, this one or another app's, the bar is full: hidden
    // items drop out of the list, so the room they leave isn't free.
    let full = !item.visible || others.contains { $0.overflow }
    let measured = (
      room: full ? -CGFloat.infinity : (others.map(\.frame.minX) + [item.frame.minX]).min()! - end,
      ownWidth: item.frame.width
    )
    if free?.room != measured.room || free?.ownWidth != measured.ownWidth { free = measured }
  }

  /// Where the front app's last menu ends, in screen points from the left.
  static func menusEnd(_ pid: pid_t) -> CGFloat? {
    guard let bar = element(AXUIElementCreateApplication(pid), "AXMenuBar") else { return nil }
    let items = (value(bar, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    return items.compactMap(frame).map(\.maxX).max()
  }

  /// Every other app's status items in the menu bar, in screen points from the left, and
  /// whether each is the « button that shows hidden items. Each app lists its own; on macOS 27
  /// MenuBarAgent lists the system's, such as Control Center and «.
  static func statusItems(excluding pid: pid_t) -> [(frame: CGRect, overflow: Bool)] {
    NSWorkspace.shared.runningApplications.filter { $0.processIdentifier != pid }
      .flatMap { app -> [(frame: CGRect, overflow: Bool)] in
        guard
          let bar = element(AXUIElementCreateApplication(app.processIdentifier), "AXExtrasMenuBar")
        else { return [] }
        let items = (value(bar, kAXChildrenAttribute) as? [AXUIElement]) ?? []
        return items.compactMap { item in
          guard let frame = frame(item), frame.width > 0 else { return nil }
          let id = value(item, kAXIdentifierAttribute) as? String
          return (frame, id == "menu-bar-overflow-indicator")
        }
      }
  }

  /// This app's own menu-bar item, from its status-bar window: where it sits, in the same
  /// coordinates as Accessibility, and whether macOS shows it or hid it behind «.
  static func ownItem() -> (frame: CGRect, visible: Bool)? {
    // Nil when the first measurement runs, before the app has started.
    guard let app = NSApp as NSApplication?,
      let window = app.windows.first(where: {
        String(describing: type(of: $0)) == "NSStatusBarWindow" && $0.frame.minY >= 0
      }),
      // Accessibility measures from the top of the main screen; windows from its bottom.
      let top = NSScreen.screens.first?.frame.maxY
    else { return nil }
    let flipped = CGRect(
      x: window.frame.minX, y: top - window.frame.maxY, width: window.frame.width,
      height: window.frame.height)
    return (flipped, window.occlusionState.contains(.visible))
  }

  private static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success
    else { return nil }
    return value
  }

  private static func element(_ parent: AXUIElement, _ name: String) -> AXUIElement? {
    guard let value = value(parent, name), CFGetTypeID(value) == AXUIElementGetTypeID()
    else { return nil }
    return (value as! AXUIElement)
  }

  private static func frame(_ element: AXUIElement) -> CGRect? {
    guard let position = value(element, kAXPositionAttribute),
      let size = value(element, kAXSizeAttribute),
      CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
    else { return nil }
    var point = CGPoint.zero
    var extent = CGSize.zero
    AXValueGetValue(position as! AXValue, .cgPoint, &point)
    AXValueGetValue(size as! AXValue, .cgSize, &extent)
    return CGRect(origin: point, size: extent)
  }
}
