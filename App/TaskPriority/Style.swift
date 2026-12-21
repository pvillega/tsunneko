import SwiftUI
import TaskPriorityCore

/// The app's look: Glass components (system materials, capsule buttons, colour symbol tiles,
/// the system accent) with time shown as bars and big rounded numbers.

extension Font {
  /// Big SF Rounded numbers for durations, countdowns and capacity.
  static func number(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
    .system(size: size, weight: weight, design: .rounded).monospacedDigit()
  }
}

/// "42m" below an hour, "1:20h" from an hour.
func compactDuration(_ minutes: Int) -> String {
  minutes < 60 ? "\(minutes)m" : "\(minutes / 60):\(String(format: "%02d", minutes % 60))h"
}

/// "42 min" below an hour, "1 h 20 m" from an hour.
func spokenDuration(_ minutes: Int) -> String {
  minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(String(format: "%02d", minutes % 60)) m"
}

/// The two places content sits. The menu-bar panel is glass, so its cards are translucent. Window
/// pages (the main window and the ritual windows) are the content layer, which Apple keeps off
/// glass: they get a grouped background with solid raised platters, as in System Settings.
enum Surface {
  static let page = dynamic(
    light: NSColor(srgbRed: 0.945, green: 0.945, blue: 0.96, alpha: 1),
    dark: NSColor(white: 0.11, alpha: 1))
  static let platter = dynamic(light: .white, dark: NSColor(white: 0.175, alpha: 1))

  static func dynamic(light: NSColor, dark: NSColor) -> Color {
    Color(
      nsColor: NSColor(name: nil) {
        $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
      })
  }
}

extension TimelineViewDefaultContext {
  /// The time to draw: the timeline's date, or the clock frozen by `TP_NOW` (`AppClock`).
  var now: Date { AppClock.fixed == nil ? date : AppClock.now }
}

extension EnvironmentValues {
  /// True inside a window page, where groups and cards are solid platters.
  @Entry var onPage = false
  /// True inside the menu-bar panel, where groups, cards and capsule buttons are Liquid Glass.
  @Entry var onGlass = false
}

/// Secondary and tertiary text. The system greys wash out on mid-tone Liquid Glass, so the
/// menu-bar panel draws them brighter; everywhere else they are the system styles.
struct PanelGrey: ShapeStyle {
  let tertiary: Bool

  func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
    guard environment.onGlass else {
      return tertiary ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary)
    }
    // Fixed greys: glass remaps the system's dynamic label colours, whatever their opacity.
    // Dark enough on light glass, and light enough on dark glass, for 4.5:1 contrast.
    let dark = environment.colorScheme == .dark
    let white: Double = tertiary ? (dark ? 0.82 : 0.3) : (dark ? 0.92 : 0.2)
    return AnyShapeStyle(Color(white: white))
  }
}

extension ShapeStyle where Self == PanelGrey {
  static var secondaryText: PanelGrey { PanelGrey(tertiary: false) }
  static var tertiaryText: PanelGrey { PanelGrey(tertiary: true) }
}

/// A coloured text style, such as orange for a warning, that stays readable on the panel's glass:
/// there it is mixed toward black, or toward white in dark mode. Elsewhere it is the colour itself.
struct ReadableTint: ShapeStyle {
  let color: Color

  func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
    guard environment.onGlass else { return color }
    let dark = environment.colorScheme == .dark
    return color.mix(with: dark ? .white : .black, by: dark ? 0.5 : 0.55)
  }
}

extension ShapeStyle where Self == ReadableTint {
  /// Text in `color`, darkened or lightened on the panel's glass. Use it for coloured text, not
  /// for fills.
  static func readable(_ color: Color) -> ReadableTint { ReadableTint(color: color) }
}

extension View {
  /// A raised card. The tint washes in from the top-right corner.
  func card(tint: Color = .accentColor, radius: CGFloat = 16) -> some View {
    modifier(CardSurface(tint: tint, radius: radius))
  }

  /// A quieter grouped surface for rows and lists, like an inset grouped form.
  func group(radius: CGFloat = 14) -> some View {
    modifier(GroupSurface(radius: radius))
  }

  /// A window page: the grouped background, with groups and cards drawn as platters.
  func windowPage() -> some View {
    environment(\.onPage, true).background(Surface.page)
  }

  /// The menu-bar panel: groups, cards and capsule buttons drawn in Liquid Glass.
  func glassPanel() -> some View {
    environment(\.onGlass, true)
  }

  /// A capsule button: Liquid Glass in the menu-bar panel, bordered everywhere else.
  func capsuleButton(prominent: Bool = false) -> some View {
    modifier(CapsuleButton(prominent: prominent))
  }

  /// Helper text under a section header or in a row: readable size, secondary colour.
  func helperText() -> some View {
    font(.callout).foregroundStyle(.secondaryText).fixedSize(horizontal: false, vertical: true)
  }
}

private struct CapsuleButton: ViewModifier {
  let prominent: Bool
  @Environment(\.onGlass) private var onGlass

  func body(content: Content) -> some View {
    switch (onGlass, prominent) {
    case (true, true): content.buttonStyle(.glassProminent)
    case (true, false): content.buttonStyle(.glass)
    case (false, true): content.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
    case (false, false): content.buttonStyle(.bordered).buttonBorderShape(.capsule)
    }
  }
}

private struct CardSurface: ViewModifier {
  let tint: Color
  let radius: CGFloat
  @Environment(\.onPage) private var onPage
  @Environment(\.onGlass) private var onGlass

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    if onGlass {
      content
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        // A faint tint: a stronger one drowns accent-coloured text on the card in dark mode.
        .glassEffect(.regular.tint(tint.opacity(0.05)), in: shape)
    } else {
      solid(content, shape: shape)
    }
  }

  func solid(_ content: Content, shape: RoundedRectangle) -> some View {
    content
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background {
        shape.fill(onPage ? Surface.platter : Color(nsColor: .controlBackgroundColor).opacity(0.9))
          .overlay(
            shape.fill(
              RadialGradient(
                colors: [tint.opacity(onPage ? 0.16 : 0.12), .clear], center: .topTrailing,
                startRadius: 0, endRadius: 260))
          )
          .shadow(color: .black.opacity(onPage ? 0.08 : 0.05), radius: 1, y: 1)
          .shadow(color: tint.opacity(onPage ? 0.14 : 0.18), radius: 12, y: 6)
      }
      .overlay(shape.strokeBorder(.primary.opacity(onPage ? 0.07 : 0), lineWidth: 0.5))
  }
}

private struct GroupSurface: ViewModifier {
  let radius: CGFloat
  @Environment(\.onPage) private var onPage
  @Environment(\.onGlass) private var onGlass

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    if onGlass {
      content.glassEffect(.regular, in: shape)
    } else if onPage {
      content
        .background {
          shape.fill(Surface.platter)
            .shadow(color: .black.opacity(0.07), radius: 1, y: 1)
            .shadow(color: .black.opacity(0.05), radius: 10, y: 4)
        }
        .overlay(shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
    } else {
      content
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55), in: shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.05), lineWidth: 0.5))
    }
  }
}

/// An SF Symbol on a colour tile, as in System Settings.
struct SymbolTile: View {
  let systemName: String
  let color: Color
  var size: CGFloat = 28

  var body: some View {
    Image(systemName: systemName)
      .font(.system(size: size * 0.5, weight: .semibold))
      .foregroundStyle(.white)
      .frame(width: size, height: size)
      .background(
        color.gradient, in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
  }
}

/// The title of a window that works in steps (setup, Weekly and Annual Review): a symbol tile, a
/// large title with the current step under it, and a capsule per step.
struct StepHeader: View {
  let title: LocalizedStringKey
  let systemImage: String
  let step: Int
  let count: Int
  let stepTitle: String

  var body: some View {
    HStack(alignment: .center, spacing: 14) {
      SymbolTile(systemName: systemImage, color: .blue, size: 46)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.largeTitle.weight(.bold))
        Text("Step \(step + 1) of \(count): \(stepTitle)")
          .font(.title3.weight(.medium)).foregroundStyle(.secondaryText)
      }
      Spacer()
      HStack(spacing: 5) {
        ForEach(0..<count, id: \.self) { item in
          Capsule().fill(item <= step ? Color.accentColor : .primary.opacity(0.14))
            .frame(width: item == step ? 28 : 14, height: 6)
        }
      }
      .animation(.snappy, value: step)
      .accessibilityHidden(true)
    }
  }
}

/// Section header above a group: symbol, title, optional trailing status.
struct GroupHeader<Trailing: View>: View {
  let title: String
  var systemImage: String? = nil
  var tint: Color = .secondary
  @ViewBuilder var trailing: Trailing
  @Environment(\.onPage) private var onPage

  var body: some View {
    // On a window page the header reads like a Tahoe form section: bold, primary, larger.
    HStack(spacing: onPage ? 8 : 6) {
      if let systemImage {
        Image(systemName: systemImage)
          .foregroundStyle(onPage && tint == .secondary ? Color.accentColor : tint)
      }
      Text(title).foregroundStyle(onPage ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondaryText))
      Spacer()
      trailing.foregroundStyle(.secondaryText)
    }
    .font(onPage ? .title3.weight(.semibold) : .caption.weight(.semibold))
    .foregroundStyle(.secondaryText)
    .padding(.horizontal, onPage ? 4 : 10)
  }
}

extension GroupHeader where Trailing == EmptyView {
  init(title: String, systemImage: String? = nil, tint: Color = .secondary) {
    self.init(title: title, systemImage: systemImage, tint: tint) { EmptyView() }
  }
}

extension Area.Kind {
  var symbol: String {
    switch self {
    case .work: "briefcase.fill"
    case .personal: "house.fill"
    case .freeTime: "leaf.fill"
    }
  }

  var tint: Color {
    switch self {
    case .work: .indigo
    case .personal: .green
    case .freeTime: .teal
    }
  }
}

extension Ritual.Kind {
  var symbol: String {
    switch self {
    case .dailyPlanning: "sunrise"
    case .shutdown: "moon"
    case .weeklyReview: "calendar.badge.checkmark"
    case .annualReview: "sparkles"
    }
  }
}

/// Today's commitments on one track, with a needle at now. The pick, when given, is drawn
/// from now for its likely estimate.
struct DayStrip: View {
  let timeline: DayTimeline
  var pickMinutes: Int? = nil
  var showsHours = true

  var body: some View {
    VStack(spacing: 4) {
      if showsHours {
        HStack {
          ForEach(Array(hourMarks.enumerated()), id: \.offset) { index, hour in
            if index > 0 { Spacer(minLength: 0) }
            Text(hour.formatted(.dateTime.hour()))
          }
        }
        .font(.number(10, weight: .semibold)).foregroundStyle(.tertiaryText)
      }
      GeometryReader { geo in
        let width = geo.size.width
        ZStack(alignment: .leading) {
          Capsule().fill(.primary.opacity(0.06))
          ForEach(Array(timeline.blocks.enumerated()), id: \.offset) { _, block in
            bar(from: block.start, to: block.end, width: width, color: color(block))
          }
          if let pickMinutes {
            let end = timeline.now.addingTimeInterval(Double(pickMinutes) * 60)
            bar(from: timeline.now, to: end, width: width, color: .accentColor.opacity(0.3))
              .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                  .strokeBorder(Color.accentColor.opacity(0.6))
                  .frame(width: span(timeline.now, end, width).width, height: 12)
                  .offset(x: span(timeline.now, end, width).x), alignment: .leading)
          }
          RoundedRectangle(cornerRadius: 1)
            .fill(.primary)
            .frame(width: 2, height: 24)
            .shadow(color: Color(nsColor: .windowBackgroundColor), radius: 0.5)
            .offset(x: x(timeline.now, in: width) - 1)
        }
      }
      .frame(height: 18)
    }
    .accessibilityElement()
    .accessibilityLabel(accessibilityText)
    .accessibilityAddTraits(.isImage)
  }

  func span(_ start: Date, _ end: Date, _ width: CGFloat) -> (x: CGFloat, width: CGFloat) {
    let left = x(start, in: width)
    return (left, max(x(end, in: width) - left, 6))
  }

  func bar(from start: Date, to end: Date, width: CGFloat, color: Color) -> some View {
    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(color)
      .frame(width: span(start, end, width).width, height: 12)
      .offset(x: span(start, end, width).x)
  }

  func color(_ block: DayTimeline.Block) -> Color {
    if block.end <= timeline.now { return .primary.opacity(0.15) }
    return block == timeline.next ? .orange : .orange.opacity(0.4)
  }

  func x(_ date: Date, in width: CGFloat) -> CGFloat {
    let range = timeline.range
    guard range.duration > 0 else { return 0 }
    let fraction = date.timeIntervalSince(range.start) / range.duration
    return CGFloat(min(max(fraction, 0), 1)) * width
  }

  /// About four whole-hour labels across the range.
  var hourMarks: [Date] {
    let hours = Int(timeline.range.duration / 3600)
    let step = max(1, Int((Double(hours) / 3).rounded()))
    return stride(from: 0, through: hours, by: step).map {
      timeline.range.start.addingTimeInterval(Double($0) * 3600)
    }
  }

  var accessibilityText: String {
    let left =
      timeline.minutesUntilLeave.map { "\(spokenDuration($0)) until the next commitment. " }
      ?? ""
    return "Day timeline. \(timeline.blocks.count) commitments today. \(left)"
  }
}

/// The pick's estimate against the time until you need to leave for the next commitment.
struct FitBar: View {
  let estimate: EstimateRange
  let minutesFree: Int?
  let wallLabel: String?

  var body: some View {
    let scale = Double(max(minutesFree ?? 0, estimate.max, 1))
    let tight = minutesFree.map { estimate.likely > $0 } ?? false
    VStack(spacing: 6) {
      GeometryReader { geo in
        let width = geo.size.width
        ZStack(alignment: .leading) {
          Capsule().fill(.primary.opacity(0.07))
          Capsule().fill((tight ? Color.orange : .accentColor).opacity(0.25))
            .frame(width: width * Double(estimate.max) / scale)
          Capsule().fill((tight ? Color.orange : .accentColor).gradient)
            .frame(width: width * Double(estimate.likely) / scale)
          if let minutesFree {
            RoundedRectangle(cornerRadius: 1.5).fill(.orange)
              .frame(width: 3, height: 16)
              .offset(x: width * Double(minutesFree) / scale - 3)
          }
        }
      }
      .frame(height: 8)
      HStack {
        Text("likely \(estimate.likely) min")
        Spacer()
        Text("up to \(estimate.max)")
        if let wallLabel {
          Spacer()
          Text(wallLabel).foregroundStyle(.readable(.orange)).lineLimit(1)
        }
      }
      .font(.number(11, weight: .semibold))
      .foregroundStyle(.secondaryText)
    }
    .accessibilityElement(children: .combine)
  }
}

/// A big rounded number with a small unit, such as 42m.
struct BigNumber: View {
  let minutes: Int
  var color: Color = .orange
  var size: CGFloat = 24

  var body: some View {
    let text = compactDuration(minutes)
    HStack(alignment: .firstTextBaseline, spacing: 1) {
      Text(text.dropLast()).font(.number(size))
      Text(String(text.last!)).font(.number(size / 2, weight: .semibold))
    }
    .foregroundStyle(.readable(color))
  }
}

/// The menu-bar item: the icon; the minutes until the next commitment starts (or until it is
/// time to leave, when it has travel) when the countdown is on and that time is close enough; and
/// the title of what Now shows, when that is on. A title too wide for the menu bar rotates through
/// its parts.
struct MenuBarLabel: View {
  let model: AppModel
  @AppStorage(MenuBarCountdown.enabledKey, store: .app) private var countdown = false
  @AppStorage(MenuBarCountdown.leadKey, store: .app) private var lead = 60
  @AppStorage(MenuBarTitle.enabledKey, store: .app) private var showsTitle = true
  @State private var page = 0

  var body: some View {
    let timeline = model.timeline(at: model.clock)
    let minutes = timeline?.minutesUntilLeave
    let countdownText = countdown ? minutes.flatMap { $0 <= lead ? compactDuration($0) : nil } : nil
    let pages = showsTitle ? MenuBarTitle.pages(of: nowTitle) : []
    let symbol = headsUpSymbol(timeline)
    Group {
      if countdownText == nil && pages.isEmpty && symbol == nil {
        Image("MenuBarIcon")
      } else {
        // A menu-bar label drops symbols inside Text, so draw it all into one template image.
        Image(
          nsImage: Self.render(
            symbol: symbol, countdown: countdownText,
            title: pages.isEmpty ? nil : pages[page % pages.count],
            titleWidth: MenuBarTitle.width(of: pages)))
      }
    }
    // A TimelineView here hides the menu-bar item, so a task turns the pages.
    .task(id: pages) {
      page = 0
      while pages.count > 1, !Task.isCancelled {
        try? await Task.sleep(for: .seconds(MenuBarTitle.seconds))
        page += 1
      }
    }
  }

  /// In place of the icon: a clock while the Now pane shows the heads-up card, or a car when it is
  /// time to leave, from the heads-up until the commitment starts.
  func headsUpSymbol(_ timeline: DayTimeline?) -> String? {
    guard let timeline else { return nil }
    if timeline.isHeadsUp, let next = timeline.next {
      return next.leaveBy < next.start ? "car.fill" : "clock.fill"
    }
    let travelling = timeline.blocks.contains {
      $0.leaveBy < $0.start && $0.leaveBy <= timeline.now && timeline.now < $0.start
    }
    return travelling ? "car.fill" : nil
  }

  /// What the Now pane shows: the pick's title, or the commitment that takes over.
  var nowTitle: String? {
    switch model.nowView(at: model.clock)?.decision {
    case .task(let pick): pick.task.title
    case .commitment(let commitment): commitment.title
    case .nothing, nil: nil
    }
  }
}

extension MenuBarLabel {
  @MainActor static func render(
    symbol: String?, countdown: String?, title: String?, titleWidth: CGFloat
  ) -> NSImage {
    let renderer = ImageRenderer(
      content: HStack(spacing: 4) {
        if let symbol {
          Image(systemName: symbol).frame(height: 16)
        } else {
          Image("MenuBarIcon").resizable().scaledToFit().frame(height: 16)
        }
        if let countdown { Text(countdown).monospacedDigit() }
        if let title {
          Text(verbatim: title).lineLimit(1).frame(width: ceil(titleWidth) + 1, alignment: .leading)
        }
      }
      .font(.system(size: 13, weight: .medium))
      .foregroundStyle(.black)
      .padding(.vertical, 1))
    renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
    let image = renderer.nsImage ?? NSImage()
    image.isTemplate = true
    return image
  }
}

enum MenuBarCountdown {
  static let enabledKey = "menuBar.countdown"
  static let leadKey = "menuBar.countdownLead"
  static let leads = [15, 30, 60, 120]
}

enum MenuBarTitle {
  static let enabledKey = "menuBar.nowTitle"
  /// The widest the title gets in the menu bar, in points, so it leaves room for other items.
  static let maxWidth: CGFloat = 200
  /// How long each part of a long title shows.
  static let seconds: TimeInterval = 3

  /// The title as one page when it fits, otherwise as parts of whole words that each fit, with
  /// "…" where a part continues.
  static func pages(of title: String?) -> [String] {
    guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty
    else { return [] }
    let font = NSFont.systemFont(ofSize: 13, weight: .medium)
    func fits(_ text: String) -> Bool {
      (text as NSString).size(withAttributes: [.font: font]).width <= maxWidth
    }
    if fits(title) { return [title] }
    var pages: [String] = []
    var current = ""
    for word in title.split(separator: " ").map(String.init) {
      let candidate = current.isEmpty ? word : "\(current) \(word)"
      if current.isEmpty || fits((pages.isEmpty ? "" : "… ") + candidate + " …") {
        current = candidate
      } else {
        pages.append(current)
        current = word
      }
    }
    pages.append(current)
    return pages.enumerated().map { index, page in
      let text = (index > 0 ? "… " : "") + page + (index < pages.count - 1 ? " …" : "")
      // A single word wider than the limit is cut.
      guard !fits(text) else { return text }
      var cut = text
      while !fits(cut + "…") && !cut.isEmpty { cut.removeLast() }
      return cut + "…"
    }
  }

  /// The width of the widest page, so the menu-bar item keeps one width while the title rotates.
  static func width(of pages: [String]) -> CGFloat {
    let font = NSFont.systemFont(ofSize: 13, weight: .medium)
    return pages.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
  }
}
