import Foundation
import Testing

@testable import TaskPriorityPurchases

private let fox = PurchaseProduct.mascot("fox").productID
private let supporter = PurchaseProduct.supporter(year: 2027).productID
private let tip = PurchaseProduct.tip("small").productID

private func fake() -> FakePurchasesBridge {
  FakePurchasesBridge(
    catalog: [fox, supporter, tip].map {
      StoreProduct(
        id: $0, displayName: $0, description: "", displayPrice: "€2.99",
        isFamilyShareable: !$0.hasSuffix("small"))
    },
    now: { Date(timeIntervalSince1970: 1_800_000_000) })
}

private func bought(_ outcome: PurchaseOutcome) throws -> PurchaseRecord {
  guard case .purchased(let record) = outcome else { throw PurchasesBridgeError.unverified }
  return record
}

/// The fake behaves as Xcode's StoreKit test store did on a Mac satellite (StoreKitFlowTests),
/// so tests of the app's store code that use it hold against StoreKit too.
struct FakePurchasesBridgeTests {
  @Test func nonConsumableIsSoldOnceAndTipsRepeat() async throws {
    let store = fake()
    let first = try bought(try await store.purchase(supporter))
    let again = try bought(try await store.purchase(supporter))
    #expect(again.id == first.id)
    let tips = [
      try bought(try await store.purchase(tip)), try bought(try await store.purchase(tip)),
    ]
    #expect(tips[0].id != tips[1].id)
    #expect(await store.currentEntitlements().map(\.productID) == [supporter])
    #expect(await store.history().count == 3)
  }

  @Test func refundArrivesAsAnUpdateAndLeavesTheEntitlements() async throws {
    let store = fake()
    let record = try bought(try await store.purchase(fox))
    var updates = store.updates().makeAsyncIterator()
    await store.refund(record.id)
    let update = await updates.next()
    #expect(update?.id == record.id)
    #expect(update?.revocationDate != nil)
    #expect(await store.currentEntitlements().isEmpty)
    #expect(await store.latest(for: fox)?.revocationDate != nil)
  }

  @Test func pendingPurchaseGrantsNothingUntilApproved() async throws {
    let store = fake()
    await store.setNextOutcome(.pending)
    #expect(try await store.purchase(fox) == .pending)
    #expect(await store.currentEntitlements().isEmpty)
    var updates = store.updates().makeAsyncIterator()
    await store.approvePending()
    #expect(await updates.next()?.productID == fox)
  }

  @Test func unknownProductThrows() async {
    await #expect(throws: PurchasesBridgeError.unknownProduct("nope")) {
      try await fake().purchase("nope")
    }
  }

  /// The ledger and the fake together: a purchase, then its refund from outside the app.
  @Test func ledgerFollowsAPurchaseAndItsRefund() async throws {
    let store = fake()
    var ledger = PurchaseLedger()
    let record = try bought(try await store.purchase(fox))
    ledger.apply(record)
    await store.finish(record)
    #expect(ledger.entitlements.owns(mascot: "fox"))
    #expect(await store.finished == [record.id])
    var updates = store.updates().makeAsyncIterator()
    await store.refund(record.id)
    if let update = await updates.next() { ledger.apply(update) }
    for current in await store.currentEntitlements() { ledger.apply(current) }
    #expect(!ledger.entitlements.owns(mascot: "fox"))
  }
}
