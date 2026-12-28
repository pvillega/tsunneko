import Foundation
import Testing

@testable import TaskPriorityPurchases

private let madrid: Calendar = {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
  return calendar
}()

/// `day` 0 is 26 February 2027, noon UTC.
private func day(_ day: Int) -> Date {
  Date(timeIntervalSince1970: 1_803_643_200 + Double(day) * 86_400)
}

private func record(
  _ id: UInt64, _ product: PurchaseProduct, on date: Int = 0, revokedOn: Int? = nil,
  original: UInt64? = nil
) -> PurchaseRecord {
  PurchaseRecord(
    id: id, originalID: original, productID: product.productID, purchaseDate: day(date),
    revocationDate: revokedOn.map(day))
}

private func ledger(_ records: PurchaseRecord...) -> PurchaseLedger {
  var ledger = PurchaseLedger()
  for record in records { ledger.apply(record) }
  return ledger
}

struct PurchaseProductTests {
  @Test(arguments: [
    ("dev.pvillega.taskpriority.guide.fox", PurchaseProduct.mascot("fox")),
    ("dev.pvillega.taskpriority.outfit.scarf", .outfit("scarf")),
    ("dev.pvillega.taskpriority.supporter.2027", .supporter(year: 2027)),
    ("dev.pvillega.taskpriority.tip.small", .tip("small")),
  ])
  func readsKnownProductIDs(id: String, product: PurchaseProduct) {
    #expect(PurchaseProduct(productID: id) == product)
    #expect(product.productID == id)
  }

  @Test(arguments: [
    "dev.pvillega.taskpriority.debug.guide.fox", "com.other.guide.fox",
    "dev.pvillega.taskpriority.guide.", "dev.pvillega.taskpriority.guide",
    "dev.pvillega.taskpriority.supporter.27", "dev.pvillega.taskpriority.supporter.20x7",
    "dev.pvillega.taskpriority.badge.gold",
  ])
  func rejectsUnknownProductIDs(id: String) {
    #expect(PurchaseProduct(productID: id) == nil)
  }

  /// The year on sale follows the user's calendar, not UTC: 23:30 UTC on 31 December is already
  /// the next year in Madrid.
  @Test func supporterOnSaleFollowsTheLocalYear() {
    let newYearsEve = Date(timeIntervalSince1970: 1_798_759_800)  // 2026-12-31T23:30Z
    #expect(PurchaseProduct.supporter(at: newYearsEve, calendar: madrid) == .supporter(year: 2027))
  }
}

struct PurchaseLedgerTests {
  @Test func boughtMascotIsOwned() {
    let entitlements = ledger(record(1, .mascot("fox"))).entitlements
    #expect(entitlements.owns(mascot: "fox"))
    #expect(!entitlements.owns(mascot: "bunny"))
    #expect(entitlements.supporterYears.isEmpty)
  }

  /// A refresh adds what it brings and never removes what it misses, such as when StoreKit is
  /// offline or answers with an empty list.
  @Test func laterTransactionsNeverRemoveEarlierOnes() {
    var ledger = ledger(record(1, .mascot("fox")))
    ledger.apply(record(2, .outfit("scarf")))
    #expect(ledger.entitlements.mascots == ["fox"])
    #expect(ledger.entitlements.outfits == ["scarf"])
  }

  @Test func revocationRemovesOnlyThatPurchase() {
    var ledger = ledger(record(1, .mascot("fox")), record(2, .mascot("bunny")))
    ledger.apply(record(1, .mascot("fox"), revokedOn: 3))
    #expect(ledger.entitlements.mascots == ["bunny"])
  }

  /// An older copy of a refunded transaction, from a cached or late refresh, must not undo the
  /// refund. Buying again makes a new transaction, which grants the mascot again.
  @Test func revokedPurchaseStaysRevokedUntilBoughtAgain() {
    var ledger = ledger(record(1, .mascot("fox")))
    ledger.apply(record(1, .mascot("fox"), revokedOn: 3))
    ledger.apply(record(1, .mascot("fox")))
    #expect(!ledger.entitlements.owns(mascot: "fox"))
    ledger.apply(record(9, .mascot("fox"), on: 5))
    #expect(ledger.entitlements.owns(mascot: "fox"))
  }

  /// A revocation can arrive before the app ever saw the purchase.
  @Test func revocationOfAnUnseenPurchaseGrantsNothing() {
    var ledger = ledger(record(1, .mascot("fox"), revokedOn: 3))
    ledger.apply(record(1, .mascot("fox")))
    #expect(ledger.entitlements.mascots.isEmpty)
  }

  @Test func unknownProductsAreIgnored() {
    let unknown = PurchaseRecord(
      id: 1, productID: "dev.pvillega.taskpriority.badge.gold", purchaseDate: day(0))
    #expect(ledger(unknown) == PurchaseLedger())
  }

  @Test func eachSupporterYearIsAPermanentBadgeWithOnePick() {
    let ledger = ledger(
      record(20, .supporter(year: 2028), on: 400), record(10, .supporter(year: 2027)))
    let entitlements = ledger.entitlements
    #expect(entitlements.supporterYears == [2027, 2028])
    #expect(entitlements.unclaimedPicks == [10, 20])
    // The 2027 badge is still owned years later.
    #expect(entitlements.supporterYears.contains(2027))
    #expect(entitlements.supports(at: day(400), calendar: madrid))
    #expect(!entitlements.supports(at: day(800), calendar: madrid))
  }

  @Test func pickedMascotIsOwnedAndThePickIsUsed() throws {
    var ledger = ledger(record(10, .supporter(year: 2027)), record(20, .supporter(year: 2028)))
    try ledger.claimPick("fox", with: 10)
    #expect(ledger.entitlements.owns(mascot: "fox"))
    #expect(ledger.entitlements.unclaimedPicks == [20])
  }

  @Test func pickNeedsAnActiveUnclaimedSupporterPurchase() throws {
    var ledger = ledger(
      record(10, .supporter(year: 2027)), record(11, .supporter(year: 2026), revokedOn: 2),
      record(12, .mascot("bunny")))
    #expect(throws: PurchaseLedger.PickError.noSuchPurchase) {
      try ledger.claimPick("fox", with: 99)
    }
    #expect(throws: PurchaseLedger.PickError.noSuchPurchase) {
      try ledger.claimPick("fox", with: 11)
    }
    #expect(throws: PurchaseLedger.PickError.noSuchPurchase) {
      try ledger.claimPick("fox", with: 12)
    }
    try ledger.claimPick("fox", with: 10)
    #expect(throws: PurchaseLedger.PickError.alreadyClaimed) {
      try ledger.claimPick("owl", with: 10)
    }
    #expect(ledger.picks == [10: "fox"])
  }

  /// The owner allows picking a mascot that is owned already. Picked that way, it stays owned
  /// when the direct purchase is refunded.
  @Test func pickOfAnOwnedMascotKeepsItAfterTheDirectRefund() throws {
    var ledger = ledger(record(1, .mascot("bunny")), record(10, .supporter(year: 2027)))
    try ledger.claimPick("bunny", with: 10)
    #expect(ledger.entitlements.unclaimedPicks.isEmpty)
    ledger.apply(record(1, .mascot("bunny"), revokedOn: 3))
    #expect(ledger.entitlements.owns(mascot: "bunny"))
  }

  /// Refunding a Supporter item takes its year badge and the mascot picked with it, but a copy of
  /// that mascot bought directly stays.
  @Test func supporterRefundTakesItsBadgeAndPickOnly() throws {
    var ledger = ledger(record(10, .supporter(year: 2027)), record(20, .supporter(year: 2028)))
    try ledger.claimPick("fox", with: 10)
    try ledger.claimPick("owl", with: 20)
    ledger.apply(record(30, .mascot("fox"), on: 5))
    ledger.apply(record(10, .supporter(year: 2027), revokedOn: 6))
    ledger.apply(record(20, .supporter(year: 2028), revokedOn: 6))
    let entitlements = ledger.entitlements
    #expect(entitlements.supporterYears.isEmpty)
    #expect(entitlements.mascots == ["fox"])
    #expect(entitlements.unclaimedPicks.isEmpty)
  }

  /// Each family member gets their own transaction for a shared Supporter item, so each picks
  /// their own mascot.
  @Test func familySharedSupporterGetsItsOwnPick() throws {
    var ledger = ledger(record(41, .supporter(year: 2027), original: 40))
    ledger.apply(record(41, .supporter(year: 2027), original: 40))
    #expect(ledger.entitlements.unclaimedPicks == [40])
    try ledger.claimPick("fox", with: 40)
    #expect(ledger.entitlements.owns(mascot: "fox"))
  }

  /// The picks are the only state StoreKit does not hold. Without them, each purchase offers its
  /// pick again.
  @Test func lostPicksAreOfferedAgain() throws {
    var picked = ledger(record(10, .supporter(year: 2027)))
    try picked.claimPick("fox", with: 10)
    let restored = ledger(record(10, .supporter(year: 2027)))
    #expect(!restored.entitlements.owns(mascot: "fox"))
    #expect(restored.entitlements.unclaimedPicks == [10])
  }

  @Test func tipsRepeatAndNeverUnlockAnything() {
    var ledger = ledger(
      record(3, .tip("large"), on: 2), record(1, .tip("small")), record(2, .tip("small"), on: 1))
    ledger.apply(record(1, .tip("small")))
    #expect(ledger.entitlements == Entitlements())
    #expect(ledger.tipHistory.map(\.id) == [1, 2, 3])
    #expect(ledger.tipHistory.map(\.size) == ["small", "small", "large"])
  }

  @Test func refundedTipStaysInHistoryMarkedRefunded() {
    var ledger = ledger(record(1, .tip("small")), record(2, .tip("medium")))
    ledger.apply(record(2, .tip("medium"), revokedOn: 1))
    ledger.apply(record(2, .tip("medium")))
    #expect(ledger.tipHistory.map(\.refunded) == [false, true])
  }

  /// The app saves the ledger and uses it at launch, before StoreKit answers.
  @Test func savedLedgerKeepsEverythingAcrossLaunches() throws {
    var ledger = ledger(
      record(1, .mascot("fox")), record(10, .supporter(year: 2027)),
      record(2, .mascot("bunny"), revokedOn: 1), record(5, .tip("small")))
    try ledger.claimPick("owl", with: 10)
    let saved = try JSONEncoder().encode(ledger)
    var launched = try JSONDecoder().decode(PurchaseLedger.self, from: saved)
    #expect(launched == ledger)
    #expect(launched.entitlements.mascots == ["fox", "owl"])
    launched.apply(record(2, .mascot("bunny")))
    #expect(!launched.entitlements.owns(mascot: "bunny"))
  }

  @Test func unlockedOwnsEveryMascotButNoBadge() {
    #expect(Entitlements.unlocked.owns(mascot: "any-future-guide"))
    #expect(Entitlements.unlocked.owns(outfit: "scarf"))
    #expect(!Entitlements.unlocked.supports(at: day(0), calendar: madrid))
  }
}
