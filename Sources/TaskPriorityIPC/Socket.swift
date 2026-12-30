import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

public enum IPCError: Error, Equatable, CustomStringConvertible {
  case pathTooLong(String)
  /// Nothing is listening on the socket: the app is not running.
  case notRunning(String)
  /// A sandbox refused the connection: tp-mcp was run as a sandboxed shell command, such as by
  /// Codex's shell tool, instead of as an MCP server.
  case sandboxed(String)
  case system(call: String, errno: Int32)
  case badMessage(String)

  public var description: String {
    switch self {
    case .pathTooLong(let path): "The socket path is too long: \(path)"
    case .notRunning(let path): "Tsunneko is not running (no socket at \(path))."
    case .sandboxed(let path):
      """
      A sandbox blocked the connection to \(path). Use Tsunneko's MCP tools (such as now) \
      instead of running tp-mcp from a shell; Codex runs MCP servers outside its sandbox.
      """
    case .system(let call, let code): "\(call) failed: \(String(cString: strerror(code)))"
    case .badMessage(let detail): "Bad message: \(detail)"
    }
  }
}

/// Where the app listens (D3): `mcp.sock` in its data folder,
/// `~/Library/Application Support/TaskPriority/` unless `TP_DATA_DIR` overrides it. In the
/// Mac App Store build it is in the app group's container instead (`socketDirectory`).
public enum IPCSocket {
  public static let fileName = "mcp.sock"
  /// The Info.plist key naming the app group, set only in the Mac App Store build.
  public static let appGroupKey = "TPAppGroup"

  public static func dataDirectory(environment: [String: String]) -> URL {
    environment["TP_DATA_DIR"].map { URL(fileURLWithPath: $0) }
      ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("TaskPriority")
  }

  /// The folder holding the socket. In the sandboxed Mac App Store build, the app and tp-mcp
  /// each have their own container, and the app's container path is too long for a socket
  /// path, so both use the app group's container, which the bundle's Info.plist names. Without
  /// that key (the personal build), or with `TP_DATA_DIR` set, it is the data folder.
  public static func socketDirectory(
    dataDirectory: URL, environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> URL {
    #if canImport(Darwin)
      if environment["TP_DATA_DIR"] == nil,
        let group = Bundle.main.object(forInfoDictionaryKey: appGroupKey) as? String,
        !group.isEmpty,
        let container = FileManager.default.containerURL(
          forSecurityApplicationGroupIdentifier: group)
      {
        return container
      }
    #endif
    return dataDirectory
  }

  public static func defaultPath(
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> String {
    socketDirectory(
      dataDirectory: dataDirectory(environment: environment), environment: environment
    )
    .appendingPathComponent(fileName).path
  }
}

/// Blocking POSIX Unix-domain sockets, the same code on macOS and Linux.
/// Messages are one line of JSON each way.
enum Socket {
  static func make() throws -> Int32 {
    #if canImport(Darwin)
      let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    #else
      let fd = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
    #endif
    guard fd >= 0 else { throw IPCError.system(call: "socket", errno: errno) }
    #if canImport(Darwin)
      var on: Int32 = 1
      setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    #endif
    return fd
  }

  /// Runs `body` with the socket address for `path`.
  static func withAddress<T>(
    _ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T
  ) throws -> T {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
      throw IPCError.pathTooLong(path)
    }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
    return withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
  }

  static func setTimeout(_ fd: Int32, seconds: Int) {
    var time = timeval()
    time.tv_sec = seconds
    let size = socklen_t(MemoryLayout<timeval>.size)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &time, size)
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &time, size)
  }

  static func writeLine(_ fd: Int32, _ data: Data) throws {
    var data = data
    data.append(0x0A)
    try data.withUnsafeBytes { raw in
      var offset = 0
      while offset < raw.count {
        #if canImport(Darwin)
          let sent = send(fd, raw.baseAddress! + offset, raw.count - offset, 0)
        #else
          let sent = send(fd, raw.baseAddress! + offset, raw.count - offset, Int32(MSG_NOSIGNAL))
        #endif
        if sent < 0 {
          if errno == EINTR { continue }
          throw IPCError.system(call: "send", errno: errno)
        }
        offset += sent
      }
    }
  }

  /// Reads up to the first newline, or to the end of the stream.
  static func readLine(_ fd: Int32, limit: Int = 4 << 20) throws -> Data {
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    while true {
      let count = recv(fd, &buffer, buffer.count, 0)
      if count < 0 {
        if errno == EINTR { continue }
        throw IPCError.system(call: "recv", errno: errno)
      }
      if count == 0 { break }
      if let newline = buffer[..<count].firstIndex(of: 0x0A) {
        data.append(contentsOf: buffer[..<newline])
        break
      }
      data.append(contentsOf: buffer[..<count])
      guard data.count <= limit else { throw IPCError.badMessage("longer than \(limit) bytes") }
    }
    guard !data.isEmpty else { throw IPCError.badMessage("empty") }
    return data
  }
}

/// Sends requests to the app's socket. One connection per request.
public struct IPCClient: Sendable {
  public var path: String
  public var timeoutSeconds: Int

  public init(path: String = IPCSocket.defaultPath(), timeoutSeconds: Int = 30) {
    self.path = path
    self.timeoutSeconds = timeoutSeconds
  }

  public func send(_ request: IPCRequest) throws -> IPCResponse {
    let fd = try Socket.make()
    defer { close(fd) }
    let status = try Socket.withAddress(path) { connect(fd, $0, $1) }
    if status != 0 {
      let code = errno
      if code == ENOENT || code == ECONNREFUSED { throw IPCError.notRunning(path) }
      if code == EPERM { throw IPCError.sandboxed(path) }
      throw IPCError.system(call: "connect", errno: code)
    }
    Socket.setTimeout(fd, seconds: timeoutSeconds)
    try Socket.writeLine(fd, try IPCCoding.encoder().encode(request))
    return try IPCCoding.decoder().decode(IPCResponse.self, from: try Socket.readLine(fd))
  }
}

/// Listens on the socket and answers each request with `handler`, one connection at a time,
/// on a background thread. The socket file is readable and writable only by the user (D3).
public final class IPCServer: @unchecked Sendable {
  public let path: String
  public let handler: IPCHandler
  private let lock = NSLock()
  private var listener: Int32 = -1
  /// `accept` on the listener; tests replace it to make it fail. Set before `start`.
  var acceptConnection: @Sendable (Int32) -> Int32 = { accept($0, nil, nil) }

  public init(path: String, handler: IPCHandler) {
    self.path = path
    self.handler = handler
  }

  public func start() throws {
    let fd = try Socket.make()
    unlink(path)  // A socket left behind by an earlier run.
    let bound = try Socket.withAddress(path) { bind(fd, $0, $1) }
    guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 16) == 0 else {
      let code = errno
      close(fd)
      throw IPCError.system(call: "bind", errno: code)
    }
    lock.withLock { listener = fd }
    let thread = Thread { [self] in acceptLoop(fd) }
    thread.name = "TaskPriority IPC"
    thread.start()
  }

  public func stop() {
    let fd = lock.withLock {
      defer { listener = -1 }
      return listener
    }
    guard fd >= 0 else { return }
    shutdown(fd, Int32(SHUT_RDWR))
    close(fd)
    unlink(path)
  }

  private func acceptLoop(_ fd: Int32) {
    while true {
      let connection = acceptConnection(fd)
      if connection < 0 {
        let code = errno
        // Only `stop` ends the loop; a failed accept leaves the listener open.
        guard lock.withLock({ listener == fd }) else { return }
        switch code {
        case EINTR, ECONNABORTED: continue
        default:
          // Out of descriptors (EMFILE, ENFILE) or another passing failure: wait, then retry.
          usleep(100_000)
          continue
        }
      }
      serve(connection)
    }
  }

  private func serve(_ connection: Int32) {
    defer { close(connection) }
    Socket.setTimeout(connection, seconds: 10)
    let response: IPCResponse
    do {
      let request = try IPCCoding.decoder().decode(
        IPCRequest.self, from: try Socket.readLine(connection))
      response = handler.handle(request)
    } catch {
      response = .failure("Bad request: \(error)")
    }
    if let data = try? IPCCoding.encoder().encode(response) {
      try? Socket.writeLine(connection, data)
    }
  }
}
