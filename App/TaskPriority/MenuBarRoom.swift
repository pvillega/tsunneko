import AppKit
import ApplicationServices
import Observation

/// How much room the menu bar has for the Now title, so a crowded bar shows the icon alone
/// instead of pushing the whole item behind macOS's overflow button (plan §7 step 15).
///
/// macOS has no API that says a status item went into the overflow, and on macOS 27 the app
/// can't see its own item. With Accessibility permission it can see where the front app's last
/// menu ends and where the status items macOS lists start; the gap between them holds this
/// item. It is measured only while the setting is on, the permission is granted and another app
/// is in front; without them `gap` is nil and the title shows as before.
@MainActor @Observable final class MenuBarRoom {
  static let enabledKey = "menuBar.fitTitle"
  static let shared = MenuBarRoom()

  /// Points from the end of the front app's menus to the first listed status item.
  private(set) var gap: CGFloat?
  /// Whether macOS lets the app read other apps' menus.
  private(set) var trusted = AXIsProcessTrusted()

  /// Room kept beyond the item's own width, for items macOS doesn't list, such as Spotlight.
  static let margin: CGFloat = 30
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
    ) { [weak self] _ in MainActor.assumeIsolated { self?.measure() } }
    timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.measure() }
    }
    measure()
  }

  /// Whether a menu-bar item `width` points wide, with the title, fits. Always true until the
  /// gap is known.
  func titleFits(width: CGFloat) -> Bool {
    guard let gap else {
      titleHidden = false
      return true
    }
    titleHidden = gap < width + Self.margin + (titleHidden ? Self.comeBack : 0)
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
      if gap != nil { gap = nil }
      return
    }
    // While the menu is open Tsunneko may be in front; its own menus say nothing about the bar.
    guard let front = NSWorkspace.shared.frontmostApplication,
      front.processIdentifier != ProcessInfo.processInfo.processIdentifier
    else { return }
    let measured = Self.menusEnd(front.processIdentifier).flatMap { end in
      Self.statusItemsStart().map { $0 - end }
    }
    if gap != measured { gap = measured }
  }

  /// Where the front app's last menu ends, in screen points from the left.
  static func menusEnd(_ pid: pid_t) -> CGFloat? {
    guard let bar = element(AXUIElementCreateApplication(pid), "AXMenuBar") else { return nil }
    let items = (value(bar, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    return items.compactMap(frame).map(\.maxX).max()
  }

  /// Where the leftmost status item macOS lists starts. macOS 27 draws them in MenuBarAgent;
  /// earlier versions in SystemUIServer or ControlCenter.
  static func statusItemsStart() -> CGFloat? {
    let hosts: Set = ["MenuBarAgent", "SystemUIServer", "ControlCenter"]
    let starts = NSWorkspace.shared.runningApplications
      .filter { $0.executableURL.map { hosts.contains($0.lastPathComponent) } ?? false }
      .compactMap { app -> CGFloat? in
        guard
          let bar = element(AXUIElementCreateApplication(app.processIdentifier), "AXExtrasMenuBar")
        else { return nil }
        let items = (value(bar, kAXChildrenAttribute) as? [AXUIElement]) ?? []
        return items.compactMap(frame).filter { $0.width > 0 }.map(\.minX).min()
      }
    return starts.min()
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
