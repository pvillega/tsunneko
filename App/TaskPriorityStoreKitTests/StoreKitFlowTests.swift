import StoreKit
import StoreKitTest
import XCTest

/// What the purchase design in the Payments readiness plan relies on StoreKit to do, checked
/// against Xcode's local store (`Tsunneko.storekit`). No Apple account or App Store Connect setup
/// is needed. The app ships no store yet: these tests talk to StoreKit directly.
///
/// All `SKTestSession`s share one test environment, so the tests clear it in `setUp` and must run
/// one at a time (the default for one XCTest class).
///
/// Not covered yet: refunds, Ask to Buy approvals and resolved interrupted purchases. In this
/// setup the session's `refundTransaction`, `approveAskToBuyTransaction` and
/// `resolveIssueForTransaction` return without error but change nothing, and no update arrives.
final class StoreKitFlowTests: XCTestCase {
  static let fox = "dev.pvillega.taskpriority.guide.fox"
  static let bunny = "dev.pvillega.taskpriority.guide.bunny"
  static let supporter2027 = "dev.pvillega.taskpriority.supporter.2027"
  static let tipSmall = "dev.pvillega.taskpriority.tip.small"
  static let tipMedium = "dev.pvillega.taskpriority.tip.medium"
  static let tipLarge = "dev.pvillega.taskpriority.tip.large"
  static let perks = [fox, bunny, supporter2027]
  static let tips = [tipSmall, tipMedium, tipLarge]

  struct Unexpected: Error {}

  var session: SKTestSession!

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

  // MARK: Helpers

  func product(_ id: String) async throws -> Product {
    let products = try await Product.products(for: [id])
    return try XCTUnwrap(products.first, "no product \(id)")
  }

  /// Buys and finishes a product, failing unless StoreKit returns a verified transaction.
  @discardableResult
  func buy(_ id: String) async throws -> Transaction {
    let result = try await product(id).purchase()
    guard case .success(.verified(let transaction)) = result else {
      XCTFail("buying \(id) gave \(result)")
      throw Unexpected()
    }
    await transaction.finish()
    return transaction
  }

  func entitlements() async -> Set<String> {
    var ids = Set<String>()
    for await result in Transaction.currentEntitlements {
      if case .verified(let transaction) = result { ids.insert(transaction.productID) }
    }
    return ids
  }

  func history(_ id: String) async -> [Transaction] {
    var transactions: [Transaction] = []
    for await result in Transaction.all {
      if case .verified(let transaction) = result, transaction.productID == id {
        transactions.append(transaction)
      }
    }
    return transactions
  }

  // MARK: Catalog

  /// Every perk can be shared with family; thank-yous are consumables, which never can be.
  func testPerksAreFamilyShareableNonConsumablesAndTipsAreConsumables() async throws {
    let products = try await Product.products(for: Self.perks + Self.tips)
    XCTAssertEqual(Set(products.map(\.id)), Set(Self.perks + Self.tips))
    for product in products where Self.perks.contains(product.id) {
      XCTAssertEqual(product.type, .nonConsumable, product.id)
      XCTAssertTrue(product.isFamilyShareable, product.id)
    }
    for product in products where Self.tips.contains(product.id) {
      XCTAssertEqual(product.type, .consumable, product.id)
      XCTAssertFalse(product.isFamilyShareable, product.id)
    }
  }

  // MARK: Mascots

  func testBoughtMascotIsACurrentEntitlement() async throws {
    let transaction = try await buy(Self.fox)
    XCTAssertEqual(transaction.ownershipType, .purchased)
    XCTAssertNil(transaction.revocationDate)
    let owned = await entitlements()
    XCTAssertEqual(owned, [Self.fox])
  }

  // MARK: Supporter

  /// Each year's Supporter item can be bought only once, so the App Store limits picks to one per
  /// year: a second purchase succeeds without adding a transaction.
  func testSupporterYearCanBeBoughtOnlyOnce() async throws {
    try await buy(Self.supporter2027)
    let again = try await product(Self.supporter2027).purchase()
    guard case .success = again else { return XCTFail("second purchase gave \(again)") }
    let transactions = await history(Self.supporter2027)
    XCTAssertEqual(transactions.count, 1)
    let owned = await entitlements()
    XCTAssertTrue(owned.contains(Self.supporter2027))
  }

  // MARK: Thank-yous

  func testThankYouCanBeBoughtAgainAndIsNeverAnEntitlement() async throws {
    let first = try await buy(Self.tipSmall)
    let second = try await buy(Self.tipSmall)
    XCTAssertNotEqual(first.id, second.id)
    try await buy(Self.tipLarge)
    let owned = await entitlements()
    XCTAssertTrue(owned.isEmpty, "tips showed as entitlements: \(owned)")
  }

  // MARK: Failures and pending purchases

  func testFailedPurchaseThrowsAndGrantsNothing() async throws {
    let fox = try await product(Self.fox)
    try await session.setSimulatedError(.generic(.unknown), forAPI: .purchase)
    do {
      let result = try await fox.purchase()
      XCTFail("a failing purchase returned \(result)")
    } catch {}
    try await session.setSimulatedError(nil, forAPI: .purchase)
    let owned = await entitlements()
    XCTAssertTrue(owned.isEmpty)
  }

  /// Without a network, buying throws a network error, but loading products throws a generic
  /// system error, so the store must treat any load failure as "store unavailable".
  func testNetworkErrorsThrowAndGrantNothing() async throws {
    let fox = try await product(Self.fox)
    let offline = StoreKitError.networkError(URLError(.notConnectedToInternet))
    try await session.setSimulatedError(.generic(offline), forAPI: .purchase)
    do {
      let result = try await fox.purchase()
      XCTFail("an offline purchase returned \(result)")
    } catch StoreKitError.networkError {
    } catch {
      XCTFail("an offline purchase threw \(error), not a network error")
    }
    try await session.setSimulatedError(nil, forAPI: .purchase)

    try await session.setSimulatedError(.generic(offline), forAPI: .loadProducts)
    do {
      let products = try await Product.products(for: [Self.fox])
      XCTAssertTrue(products.isEmpty, "loaded \(products.count) products offline")
    } catch {}
    try await session.setSimulatedError(nil, forAPI: .loadProducts)

    let owned = await entitlements()
    XCTAssertTrue(owned.isEmpty)
  }

  /// Ask to Buy returns `.pending` and grants nothing until the purchase is approved.
  func testAskToBuyIsPendingAndGrantsNothing() async throws {
    session.askToBuyEnabled = true
    let result = try await product(Self.fox).purchase()
    guard case .pending = result else { return XCTFail("Ask to Buy gave \(result)") }
    let owned = await entitlements()
    XCTAssertTrue(owned.isEmpty)
  }

  /// An interrupted purchase (the buyer must act outside the app) does not succeed at once and
  /// grants nothing until it is resolved.
  func testInterruptedPurchaseGrantsNothingUntilResolved() async throws {
    session.interruptedPurchasesEnabled = true
    let fox = try await product(Self.fox)
    do {
      let result = try await fox.purchase()
      if case .success = result { XCTFail("an interrupted purchase succeeded at once") }
    } catch {}
    let owned = await entitlements()
    XCTAssertTrue(owned.isEmpty)
  }
}
