import Foundation

/// A transaction StoreKit verified, in plain types. The bridge passes only verified transactions:
/// an unverified one never reaches the ledger.
public struct PurchaseRecord: Codable, Hashable, Sendable {
  public var id: UInt64
  /// The first transaction of this purchase. A non-consumable keeps it across restores and
  /// refund updates; each family member who shares a purchase gets their own.
  public var originalID: UInt64
  public var productID: String
  public var purchaseDate: Date
  /// Set when the App Store refunded or revoked the purchase, or family sharing ended.
  public var revocationDate: Date?

  public init(
    id: UInt64, originalID: UInt64? = nil, productID: String, purchaseDate: Date,
    revocationDate: Date? = nil
  ) {
    self.id = id
    self.originalID = originalID ?? id
    self.productID = productID
    self.purchaseDate = purchaseDate
    self.revocationDate = revocationDate
  }
}

/// One thank-you, kept for the "your support" history.
public struct Tip: Codable, Hashable, Sendable {
  public var id: UInt64
  public var size: String
  public var date: Date
  public var refunded: Bool
}

/// What the user may use now.
public struct Entitlements: Equatable, Sendable {
  public var mascots: Set<String> = []
  public var outfits: Set<String> = []
  /// Years of the Supporter items owned. Each is a permanent badge, such as "Supporter 2027".
  public var supporterYears: Set<Int> = []
  /// Supporter purchases whose mascot pick is not chosen yet, by `originalID`, oldest first.
  public var unclaimedPicks: [UInt64] = []
  /// Every mascot and outfit, for builds with purchases off. No Supporter badge.
  public var everything = false

  public init() {}

  /// Builds with purchases off: personal builds keep every mascot and sell nothing.
  public static let unlocked: Entitlements = {
    var entitlements = Entitlements()
    entitlements.everything = true
    return entitlements
  }()

  public func owns(mascot id: String) -> Bool { everything || mascots.contains(id) }
  public func owns(outfit id: String) -> Bool { everything || outfits.contains(id) }

  /// Whether the user supports the app in the calendar year of `date`.
  public func supports(at date: Date, calendar: Calendar) -> Bool {
    supporterYears.contains(calendar.component(.year, from: date))
  }
}

/// Every verified purchase the app has seen, and the mascot picked with each Supporter item.
///
/// It is saved between launches, so the app knows what is owned before StoreKit answers and while
/// it is offline. A purchase is added by any verified transaction, from a purchase, an update or a
/// refresh of the current entitlements. It is removed only by a verified revocation: a refresh
/// that misses something, or fails, removes nothing, and a revoked purchase never comes back from
/// an older copy of its transaction.
public struct PurchaseLedger: Codable, Equatable, Sendable {
  public enum PickError: Error, Equatable {
    /// No active Supporter purchase has this `originalID`.
    case noSuchPurchase
    case alreadyClaimed
  }

  /// Non-consumables by `originalID`, revoked ones included.
  public private(set) var purchases: [UInt64: PurchaseRecord] = [:]
  /// Thank-yous by transaction ID.
  public private(set) var tips: [UInt64: Tip] = [:]
  /// The mascot pack picked with each Supporter purchase, by its `originalID`. StoreKit does not
  /// hold this; when it is lost, the purchase shows as an unclaimed pick again.
  public private(set) var picks: [UInt64: String] = [:]

  public init() {}

  public mutating func apply(_ record: PurchaseRecord) {
    guard let product = PurchaseProduct(productID: record.productID) else { return }
    if case .tip(let size) = product {
      let refunded = record.revocationDate != nil || tips[record.id]?.refunded == true
      tips[record.id] = Tip(
        id: record.id, size: size, date: record.purchaseDate, refunded: refunded)
      return
    }
    if purchases[record.originalID]?.revocationDate != nil { return }
    purchases[record.originalID] = record
  }

  /// Chooses the mascot for an unclaimed Supporter purchase. The mascot is then owned for as long
  /// as that purchase is. It may be one the user owns already, which keeps it if the other
  /// purchase is refunded.
  public mutating func claimPick(_ mascot: String, with originalID: UInt64) throws(PickError) {
    guard let record = purchases[originalID], record.revocationDate == nil,
      case .supporter = PurchaseProduct(productID: record.productID)
    else { throw .noSuchPurchase }
    if picks[originalID] != nil { throw .alreadyClaimed }
    picks[originalID] = mascot
  }

  /// Thank-yous, oldest first, for the "your support" history.
  public var tipHistory: [Tip] {
    tips.values.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
  }

  public var entitlements: Entitlements {
    var result = Entitlements()
    let active = purchases.values.filter { $0.revocationDate == nil }
      .sorted { ($0.purchaseDate, $0.originalID) < ($1.purchaseDate, $1.originalID) }
    for record in active {
      switch PurchaseProduct(productID: record.productID) {
      case .mascot(let id): result.mascots.insert(id)
      case .outfit(let id): result.outfits.insert(id)
      case .supporter(let year):
        result.supporterYears.insert(year)
        if let pick = picks[record.originalID] {
          result.mascots.insert(pick)
        } else {
          result.unclaimedPicks.append(record.originalID)
        }
      case .tip, nil: break
      }
    }
    return result
  }
}
