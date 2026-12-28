import Foundation

/// What a product ID sells. Product IDs are the Release bundle ID followed by the kind:
/// `guide.<pack id>`, `outfit.<id>`, `supporter.<year>` or `tip.<size>` (Payments readiness plan,
/// section 2). Mascots, outfits and Supporter years are non-consumables; tips are consumables.
public enum PurchaseProduct: Hashable, Sendable {
  case mascot(String)
  case outfit(String)
  /// One year's Supporter item: a permanent year badge and one mascot pick.
  case supporter(year: Int)
  /// A thank-you that unlocks nothing.
  case tip(String)

  public static let prefix = "dev.pvillega.taskpriority."

  /// The product an App Store product ID sells, or nil for an ID this build does not know.
  public init?(productID: String) {
    guard productID.hasPrefix(Self.prefix) else { return nil }
    let parts = productID.dropFirst(Self.prefix.count).split(
      separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
    guard parts.count == 2, !parts[1].isEmpty else { return nil }
    let name = String(parts[1])
    switch parts[0] {
    case "guide": self = .mascot(name)
    case "outfit": self = .outfit(name)
    case "tip": self = .tip(name)
    case "supporter":
      guard name.count == 4, name.allSatisfy(\.isASCII), let year = Int(name) else { return nil }
      self = .supporter(year: year)
    default: return nil
    }
  }

  public var productID: String {
    switch self {
    case .mascot(let id): Self.prefix + "guide." + id
    case .outfit(let id): Self.prefix + "outfit." + id
    case .supporter(let year): Self.prefix + "supporter.\(year)"
    case .tip(let size): Self.prefix + "tip." + size
    }
  }

  /// The Supporter item on sale at `date`: the one for its calendar year.
  public static func supporter(at date: Date, calendar: Calendar) -> PurchaseProduct {
    .supporter(year: calendar.component(.year, from: date))
  }
}
