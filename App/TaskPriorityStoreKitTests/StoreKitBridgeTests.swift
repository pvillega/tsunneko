import StoreKit
import StoreKitTest
import TaskPriorityPurchases
import XCTest

/// `StoreKitBridge` against Xcode's local store (`Tsunneko.storekit`), with the ledger it feeds.
final class StoreKitBridgeTests: XCTestCase {
  let fox = PurchaseProduct.mascot("fox").productID
  let supporter = PurchaseProduct.supporter(year: 2027).productID
  let tip = PurchaseProduct.tip("small").productID
  let bridge = StoreKitBridge()
  var session: SKTestSession!

  struct NotPurchased: Error {}

  override func setUp() async throws {
    session = try SKTestSession(configurationFileNamed: "Tsunneko")
    session.resetToDefaultState()
    session.disableDialogs = true
    session.clearTransactions()
  }

  override func tearDown() async throws {
    session.resetToDefaultState()
    session.clearTransactions()
  }

  func bought(_ productID: String) async throws -> PurchaseRecord {
    guard case .purchased(let record) = try await bridge.purchase(productID) else {
      throw NotPurchased()
    }
    return record
  }

  func unfinishedIDs() async -> [UInt64] {
    var ids: [UInt64] = []
    for await result in Transaction.unfinished {
      if case .verified(let transaction) = result { ids.append(transaction.id) }
    }
    return ids
  }

  func testProductsCarryTheStoreDetails() async throws {
    let products = try await bridge.products(for: [fox, tip])
    let foxProduct = try XCTUnwrap(products.first { $0.id == fox })
    XCTAssertEqual(foxProduct.displayName, "Fox guide")
    XCTAssertTrue(foxProduct.isFamilyShareable)
    XCTAssertFalse(try XCTUnwrap(products.first { $0.id == tip }).isFamilyShareable)
  }

  func testUnknownProductThrows() async throws {
    let unknown = PurchaseProduct.mascot("dragon").productID
    do {
      let outcome = try await bridge.purchase(unknown)
      XCTFail("buying an unknown product gave \(outcome)")
    } catch PurchasesBridgeError.unknownProduct(let id) {
      XCTAssertEqual(id, unknown)
    }
  }

  /// A purchase stays unfinished until the app records it, then `finish` clears it.
  func testPurchaseIsOwnedAndFinishedAfterTheLedgerHasIt() async throws {
    let record = try await bought(fox)
    XCTAssertEqual(record.productID, fox)
    XCTAssertNil(record.revocationDate)
    var ledger = PurchaseLedger()
    ledger.apply(record)
    XCTAssertTrue(ledger.entitlements.owns(mascot: "fox"))
    let unfinished = await unfinishedIDs()
    XCTAssertEqual(unfinished, [record.id])
    await bridge.finish(record)
    let afterFinish = await unfinishedIDs()
    XCTAssertTrue(afterFinish.isEmpty)
    let current = await bridge.currentEntitlements()
    XCTAssertEqual(current.map(\.id), [record.id])
  }

  /// A new ledger rebuilt from the store, as after a reinstall, owns the Supporter year and offers
  /// its pick again.
  func testLedgerRebuiltFromTheStoreOffersThePickAgain() async throws {
    let record = try await bought(supporter)
    await bridge.finish(record)
    var ledger = PurchaseLedger()
    for current in await bridge.currentEntitlements() { ledger.apply(current) }
    XCTAssertEqual(ledger.entitlements.supporterYears, [2027])
    XCTAssertEqual(ledger.entitlements.unclaimedPicks, [record.originalID])
    let latest = await bridge.latest(for: supporter)
    XCTAssertEqual(latest?.id, record.id)
  }

  /// The host keeps consumable history (`SKIncludeConsumableInAppPurchaseHistory`), as Tsunneko
  /// will, so finished tips come back for the support history.
  func testFinishedTipsStayInHistory() async throws {
    for _ in 0..<2 { await bridge.finish(try await bought(tip)) }
    let current = await bridge.currentEntitlements()
    XCTAssertTrue(current.isEmpty)
    var ledger = PurchaseLedger()
    for record in await bridge.history() { ledger.apply(record) }
    XCTAssertEqual(ledger.tipHistory.count, 2)
  }

  func testAskToBuyIsPending() async throws {
    session.askToBuyEnabled = true
    let outcome = try await bridge.purchase(fox)
    XCTAssertEqual(outcome, .pending)
    let current = await bridge.currentEntitlements()
    XCTAssertTrue(current.isEmpty)
  }
}
