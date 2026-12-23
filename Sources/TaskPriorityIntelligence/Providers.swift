import Foundation
import TaskPriorityCore

/// A task as a model sees it: an opaque id and its text. Nothing else is sent.
public struct TaskText: Hashable, Sendable, Codable {
  public var id: String
  public var title: String

  public init(id: String, title: String) {
    self.id = id
    self.title = title
  }
}

/// Estimates tasks as minute ranges (C17, Q13).
public protocol EstimateProvider: Sendable {
  var name: String { get }
  func estimate(_ tasks: [TaskText]) async throws -> [String: EstimateRange]
}

/// Finds groups of ids that describe the same real-world action (C18, Q15). The owner confirms merges.
public protocol DuplicateFinder: Sendable {
  var name: String { get }
  func duplicateGroups(_ tasks: [TaskText]) async throws -> [[String]]
}

public enum IntelligenceError: Error, Equatable, CustomStringConvertible {
  case unavailable(String)
  case failed(String)
  case badResponse(String)

  public var description: String {
    switch self {
    case .unavailable(let why): why
    case .failed(let why): why
    case .badResponse(let why): "The model's answer could not be read: \(why)"
    }
  }
}

// MARK: Parsing (shared by providers and tests)

enum ModelJSON {
  /// Decodes JSON from a model's reply, tolerating Markdown code fences and text around the object.
  static func decode<T: Decodable>(_ type: T.Type, from text: String) throws -> T {
    var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if let start = body.firstIndex(of: "{"), let end = body.lastIndex(of: "}") {
      guard start < end else { throw IntelligenceError.badResponse("No JSON object in: \(body)") }
      body = String(body[start...end])
    }
    do {
      return try JSONDecoder().decode(T.self, from: Data(body.utf8))
    } catch {
      throw IntelligenceError.badResponse("\(error)")
    }
  }

  struct Estimates: Codable {
    struct Item: Codable {
      var id: String
      var min: Int
      var likely: Int
      var max: Int
    }
    var estimates: [Item]
  }

  struct Duplicates: Codable {
    var duplicateGroups: [[String]]
    enum CodingKeys: String, CodingKey { case duplicateGroups = "duplicate_groups" }
  }

  /// Keeps estimates for known ids, ordering each range so min ≤ likely ≤ max and dropping negatives.
  static func ranges(_ estimates: Estimates, known: Set<String>) -> [String: EstimateRange] {
    var result: [String: EstimateRange] = [:]
    for item in estimates.estimates where known.contains(item.id) {
      let values = [item.min, item.likely, item.max].map { Swift.max(0, $0) }.sorted()
      // Over a week is no estimate for one action, and huge values overflow the load sums.
      guard values[2] > 0, values[2] <= 7 * 24 * 60 else { continue }
      result[item.id] = EstimateRange(min: values[0], likely: values[1], max: values[2])
    }
    return result
  }

  /// Keeps groups of two or more known ids, each id in one group only.
  static func groups(_ duplicates: Duplicates, known: Set<String>) -> [[String]] {
    var seen = Set<String>()
    var result: [[String]] = []
    for group in duplicates.duplicateGroups {
      var clean: [String] = []
      for id in group where known.contains(id) && !seen.contains(id) && !clean.contains(id) {
        clean.append(id)
      }
      if clean.count >= 2 {
        seen.formUnion(clean)
        result.append(clean)
      }
    }
    return result
  }
}

// MARK: Codex (R4-Q2, R4-Q3)

/// Runs a command and returns its exit status and output. Abstracted so tests need no `codex`.
public protocol CommandRunner: Sendable {
  func run(_ executable: URL, arguments: [String]) async throws -> (status: Int32, output: String)
}

public struct ProcessRunner: CommandRunner {
  public init() {}

  public func run(_ executable: URL, arguments: [String]) async throws -> (
    status: Int32, output: String
  ) {
    try await withCheckedThrowingContinuation { continuation in
      let process = Process()
      process.executableURL = executable
      process.arguments = arguments
      let pipe = Pipe()
      process.standardOutput = pipe
      process.standardError = pipe
      process.standardInput = FileHandle.nullDevice
      // Read the output while the process runs: a full pipe would block it from exiting.
      let output = Output()
      let done = DispatchGroup()
      done.enter()
      process.terminationHandler = { _ in done.leave() }
      do { try process.run() } catch {
        continuation.resume(throwing: error)
        return
      }
      done.enter()
      DispatchQueue.global().async {
        output.data = pipe.fileHandleForReading.readDataToEndOfFile()
        done.leave()
      }
      done.notify(queue: .global()) {
        continuation.resume(
          returning: (process.terminationStatus, String(decoding: output.data, as: UTF8.self)))
      }
    }
  }

  /// Written once by the reader before `done` is left, and read only after it is.
  private final class Output: @unchecked Sendable {
    var data = Data()
  }
}

/// Estimates and duplicate batches through `codex exec`, using the owner's ChatGPT sign-in.
/// Task text goes to OpenAI under the owner's plan (section 4).
public struct CodexProvider: EstimateProvider, DuplicateFinder {
  public enum Model: String, CaseIterable, Sendable, Codable {
    case solLow = "gpt-6.2-sol/low"
    case terraLow = "gpt-6.1-terra/low"

    var id: String { String(rawValue.split(separator: "/")[0]) }
    var effort: String { String(rawValue.split(separator: "/")[1]) }
  }

  public var model: Model
  public var executable: URL
  public var runner: any CommandRunner
  public var name: String { "Codex \(model.rawValue)" }

  public init(model: Model = .solLow, executable: URL, runner: any CommandRunner = ProcessRunner())
  {
    self.model = model
    self.executable = executable
    self.runner = runner
  }

  /// Finds the `codex` binary in the usual install locations, or nil when Codex isn't installed.
  public static func locate(environment: [String: String] = ProcessInfo.processInfo.environment)
    -> URL?
  {
    let home = environment["HOME"] ?? NSHomeDirectory()
    var candidates = (environment["PATH"] ?? "").split(separator: ":").map {
      "\($0)/codex"
    }
    candidates += [
      "/opt/homebrew/bin/codex", "/usr/local/bin/codex", "\(home)/.local/bin/codex",
      "\(home)/.npm-global/bin/codex", "\(home)/.bun/bin/codex",
    ]
    return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
      .map { URL(fileURLWithPath: $0) }
  }

  static let estimateSchema = """
    {"type":"object","additionalProperties":false,"required":["estimates"],"properties":{"estimates":{"type":"array","items":{"type":"object","additionalProperties":false,"required":["id","min","likely","max"],"properties":{"id":{"type":"string"},"min":{"type":"integer"},"likely":{"type":"integer"},"max":{"type":"integer"}}}}}}
    """
  static let duplicateSchema = """
    {"type":"object","additionalProperties":false,"required":["duplicate_groups"],"properties":{"duplicate_groups":{"type":"array","items":{"type":"array","items":{"type":"string"}}}}}
    """

  static func list(_ tasks: [TaskText]) -> String {
    tasks.map { "\($0.id): \($0.title.replacingOccurrences(of: "\n", with: " "))" }
      .joined(separator: "\n")
  }

  static func estimatePrompt(_ tasks: [TaskText]) -> String {
    """
    For each task below, estimate the minutes one person needs as min, likely and max. \
    Reply with JSON only: {"estimates":[{"id":"t01","min":0,"likely":0,"max":0}]}

    \(list(tasks))
    """
  }

  static func duplicatePrompt(_ tasks: [TaskText]) -> String {
    """
    List groups of ids below that are duplicates of the same real-world action. Different \
    people, clients or documents are NOT duplicates. Reply with JSON only: \
    {"duplicate_groups":[["t01","t13"]]}

    \(list(tasks))
    """
  }

  func arguments(prompt: String, schema: URL, output: URL) -> [String] {
    [
      "exec", "--skip-git-repo-check", "--ephemeral", "-m", model.id,
      "-c", "model_reasoning_effort=\(model.effort)",
      // Task titles can come from shared lists or MCP clients, so a prompt injection must not
      // reach the owner's Codex config (MCP servers, sandbox, approvals), the web or the disk.
      "--ignore-user-config", "--ignore-rules", "--sandbox", "read-only",
      "-c", #"web_search="disabled""#, "-C", schema.deletingLastPathComponent().path,
      "--output-schema", schema.path,
      "-o", output.path, prompt,
    ]
  }

  func ask(_ prompt: String, schema: String) async throws -> String {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "task-priority-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let schemaURL = dir.appendingPathComponent("schema.json")
    let outputURL = dir.appendingPathComponent("answer.json")
    try schema.write(to: schemaURL, atomically: true, encoding: .utf8)
    let result = try await runner.run(
      executable, arguments: arguments(prompt: prompt, schema: schemaURL, output: outputURL))
    guard result.status == 0, let answer = try? String(contentsOf: outputURL, encoding: .utf8)
    else {
      let hint =
        result.output.localizedCaseInsensitiveContains("login")
        ? " Run `codex login` in Terminal." : ""
      throw IntelligenceError.failed(
        "codex exec failed (status \(result.status)).\(hint) \(result.output.suffix(300))")
    }
    return answer
  }

  public func estimate(_ tasks: [TaskText]) async throws -> [String: EstimateRange] {
    guard !tasks.isEmpty else { return [:] }
    let answer = try await ask(Self.estimatePrompt(tasks), schema: Self.estimateSchema)
    return ModelJSON.ranges(
      try ModelJSON.decode(ModelJSON.Estimates.self, from: answer), known: Set(tasks.map(\.id)))
  }

  public func duplicateGroups(_ tasks: [TaskText]) async throws -> [[String]] {
    guard tasks.count >= 2 else { return [] }
    let answer = try await ask(Self.duplicatePrompt(tasks), schema: Self.duplicateSchema)
    return ModelJSON.groups(
      try ModelJSON.decode(ModelJSON.Duplicates.self, from: answer), known: Set(tasks.map(\.id)))
  }
}
