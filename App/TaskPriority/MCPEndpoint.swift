import Foundation
import TaskPriorityIPC

/// The local socket `tp-mcp` talks to (M9, D3): `mcp.sock` in the data folder, mode 0600.
/// MCP calls go through the same `TaskService` and engine context as the UI (R2-Q10).
@MainActor
enum MCPEndpoint {
  private(set) static var server: IPCServer?

  static func start(_ model: AppModel) {
    guard server == nil else { return }
    let handler = IPCHandler(
      service: model.service,
      engineContext: { now in try model.engineContext(now: now) },
      changed: {
        Task { @MainActor in
          model.changed()
          model.syncNow()
        }
      },
      clock: { AppClock.now },
      statsConfig: { AppModel.statsConfig(AppSettings.load()) },
      streaks: { now in try model.uncachedStreaks(at: now) })
    let server = IPCServer(
      path: model.dataDirectory.appendingPathComponent(IPCSocket.fileName).path, handler: handler)
    do {
      try server.start()
      self.server = server
    } catch {
      model.lastError = "MCP endpoint: \(error)"
    }
  }
}
