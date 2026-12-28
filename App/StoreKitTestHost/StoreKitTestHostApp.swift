import StoreKit
import SwiftUI

/// Hosts `TaskPriorityStoreKitTests`: a menu-bar app like Tsunneko, with no model and no data.
/// StoreKit needs a host that shows a scene. Hosted in Tsunneko, which shows none while it hosts
/// tests (`AppEntry`), `purchase()` throws `invalidPresentationContext`. Like any app that buys,
/// it listens on `Transaction.updates` from launch; StoreKit warns on every purchase otherwise.
@main
struct StoreKitTestHostApp: App {
  init() {
    Task.detached {
      for await _ in Transaction.updates {}
    }
  }

  var body: some Scene {
    MenuBarExtra("StoreKit test host", systemImage: "cart") {
      Text("Hosts the StoreKit tests.").padding()
    }
    .menuBarExtraStyle(.window)
  }
}
