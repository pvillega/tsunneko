#if canImport(StoreKit)
  import StoreKit

  /// The App Store, through StoreKit 2. The only StoreKit code in the package. It hands on
  /// verified transactions only: an unverified purchase throws, and unverified transactions in the
  /// other sequences are skipped.
  public struct StoreKitBridge: PurchasesBridge {
    public init() {}

    public func products(for ids: [String]) async throws -> [StoreProduct] {
      try await Product.products(for: ids).map { product in
        StoreProduct(
          id: product.id, displayName: product.displayName, description: product.description,
          displayPrice: product.displayPrice, isFamilyShareable: product.isFamilyShareable)
      }
    }

    public func purchase(_ productID: String) async throws -> PurchaseOutcome {
      guard let product = try await Product.products(for: [productID]).first else {
        throw PurchasesBridgeError.unknownProduct(productID)
      }
      switch try await product.purchase() {
      case .success(.verified(let transaction)): return .purchased(PurchaseRecord(transaction))
      case .success(.unverified): throw PurchasesBridgeError.unverified
      case .pending: return .pending
      case .userCancelled: return .cancelled
      @unknown default: return .cancelled
      }
    }

    public func currentEntitlements() async -> [PurchaseRecord] {
      await records(Transaction.currentEntitlements)
    }

    public func history() async -> [PurchaseRecord] {
      await records(Transaction.all)
    }

    public func latest(for productID: String) async -> PurchaseRecord? {
      guard case .verified(let transaction)? = await Transaction.latest(for: productID) else {
        return nil
      }
      return PurchaseRecord(transaction)
    }

    public func finish(_ record: PurchaseRecord) async {
      for await result in Transaction.unfinished {
        if case .verified(let transaction) = result, transaction.id == record.id {
          await transaction.finish()
          return
        }
      }
    }

    public func updates() -> AsyncStream<PurchaseRecord> {
      AsyncStream { continuation in
        let task = Task {
          for await result in Transaction.updates {
            if case .verified(let transaction) = result {
              continuation.yield(PurchaseRecord(transaction))
            }
          }
          continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
      }
    }

    public func restore() async throws {
      try await AppStore.sync()
    }

    private func records(_ sequence: Transaction.Transactions) async -> [PurchaseRecord] {
      var records: [PurchaseRecord] = []
      for await result in sequence {
        if case .verified(let transaction) = result { records.append(PurchaseRecord(transaction)) }
      }
      return records
    }
  }

  extension PurchaseRecord {
    init(_ transaction: Transaction) {
      self.init(
        id: transaction.id, originalID: transaction.originalID, productID: transaction.productID,
        purchaseDate: transaction.purchaseDate, revocationDate: transaction.revocationDate)
    }
  }
#endif
