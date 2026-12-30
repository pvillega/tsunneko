import Foundation

/// A product on sale, with the store's localized name and price.
public struct StoreProduct: Hashable, Sendable {
  public var id: String
  public var displayName: String
  public var description: String
  public var displayPrice: String
  public var isFamilyShareable: Bool

  public init(
    id: String, displayName: String, description: String, displayPrice: String,
    isFamilyShareable: Bool
  ) {
    self.id = id
    self.displayName = displayName
    self.description = description
    self.displayPrice = displayPrice
    self.isFamilyShareable = isFamilyShareable
  }
}

public enum PurchaseOutcome: Hashable, Sendable {
  /// Bought and verified. Record it in the ledger, then `finish` it.
  case purchased(PurchaseRecord)
  /// Waiting for Ask to Buy or for the buyer to act outside the app. If it completes, it arrives
  /// through `updates()`.
  case pending
  case cancelled
}

public enum PurchasesBridgeError: Error, Equatable {
  case unknownProduct(String)
  /// The store returned a transaction that failed verification. It grants nothing.
  case unverified
}

/// The store, as the app sees it. `StoreKitBridge` talks to the App Store; `FakePurchasesBridge`
/// stands in for it in tests and on fake data. Every transaction it returns is verified.
public protocol PurchasesBridge: Sendable {
  func products(for ids: [String]) async throws -> [StoreProduct]
  func purchase(_ productID: String) async throws -> PurchaseOutcome
  /// Non-consumables the user owns now. Refunded and revoked ones are left out.
  func currentEntitlements() async -> [PurchaseRecord]
  /// Every transaction, tips included when the app keeps consumable history.
  func history() async -> [PurchaseRecord]
  /// The newest transaction for a product, refunded or not, to catch a refund made while the app
  /// was closed.
  func latest(for productID: String) async -> PurchaseRecord?
  /// Tells the store the purchase is recorded, after the ledger has it.
  func finish(_ record: PurchaseRecord) async
  /// Transactions made or changed outside `purchase`: refunds, Ask to Buy approvals, purchases on
  /// another Mac. Start listening at launch.
  func updates() -> AsyncStream<PurchaseRecord>
  /// Asks the App Store for the latest transactions. It may ask the user to sign in, so call it
  /// only when they press Restore Purchases.
  func restore() async throws
}

/// A store kept in memory, for tests and fake data. Purchases succeed unless `nextOutcome` says
/// otherwise; `refund` and `approve` act as the App Store would from outside the app.
public actor FakePurchasesBridge: PurchasesBridge {
  public enum Next: Sendable { case succeed, pending, cancel, fail }

  public var catalog: [StoreProduct]
  public var nextOutcome = Next.succeed
  public private(set) var transactions: [PurchaseRecord] = []
  public private(set) var finished: Set<UInt64> = []
  /// How many times anything asked the store, so a test can check that nothing did.
  public private(set) var calls = 0
  private var pending: [String] = []
  private var nextID: UInt64 = 1
  private let now: @Sendable () -> Date
  private let stream: AsyncStream<PurchaseRecord>
  private let continuation: AsyncStream<PurchaseRecord>.Continuation

  public struct Failure: Error {}

  public init(catalog: [StoreProduct], now: @escaping @Sendable () -> Date = { Date() }) {
    self.catalog = catalog
    self.now = now
    (stream, continuation) = AsyncStream.makeStream()
  }

  public func setNextOutcome(_ next: Next) { nextOutcome = next }

  public func products(for ids: [String]) throws -> [StoreProduct] {
    calls += 1
    return catalog.filter { ids.contains($0.id) }
  }

  public func purchase(_ productID: String) throws -> PurchaseOutcome {
    calls += 1
    guard catalog.contains(where: { $0.id == productID }) else {
      throw PurchasesBridgeError.unknownProduct(productID)
    }
    switch nextOutcome {
    case .fail: throw Failure()
    case .cancel: return .cancelled
    case .pending:
      pending.append(productID)
      return .pending
    case .succeed:
      // The App Store sells a non-consumable once: buying it again returns the same purchase.
      if !isConsumable(productID),
        let owned = transactions.last(where: {
          $0.productID == productID && $0.revocationDate == nil
        })
      {
        return .purchased(owned)
      }
      return .purchased(record(productID))
    }
  }

  public func currentEntitlements() -> [PurchaseRecord] {
    calls += 1
    return transactions.filter { !isConsumable($0.productID) && $0.revocationDate == nil }
  }

  public func history() -> [PurchaseRecord] {
    calls += 1
    return transactions
  }

  public func latest(for productID: String) -> PurchaseRecord? {
    calls += 1
    return transactions.last { $0.productID == productID }
  }

  public func finish(_ record: PurchaseRecord) {
    calls += 1
    finished.insert(record.id)
  }

  public nonisolated func updates() -> AsyncStream<PurchaseRecord> { stream }

  public func restore() {
    calls += 1
  }

  /// The App Store refunds a purchase; the app hears about it through `updates()`.
  public func refund(_ id: UInt64) {
    guard let index = transactions.firstIndex(where: { $0.id == id }) else { return }
    transactions[index].revocationDate = now()
    continuation.yield(transactions[index])
  }

  /// A pending purchase completes outside the app, as after an Ask to Buy approval.
  public func approvePending() {
    for productID in pending { continuation.yield(record(productID)) }
    pending = []
  }

  private func record(_ productID: String) -> PurchaseRecord {
    let record = PurchaseRecord(id: nextID, productID: productID, purchaseDate: now())
    nextID += 1
    transactions.append(record)
    return record
  }

  private func isConsumable(_ productID: String) -> Bool {
    if case .tip = PurchaseProduct(productID: productID) { return true }
    return false
  }
}
