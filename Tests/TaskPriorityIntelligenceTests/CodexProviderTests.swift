import Foundation
import TaskPriorityCore
import Testing

@testable import TaskPriorityCodex
@testable import TaskPriorityIntelligence

/// Plays `codex exec`: checks the arguments and writes a canned answer to the `-o` file.
struct FakeCodex: CommandRunner {
  var answer: String
  var status: Int32 = 0
  var output = ""
  let seen = Seen()

  final class Seen: @unchecked Sendable { var arguments: [String] = [] }

  func run(_ executable: URL, arguments: [String]) async throws -> (status: Int32, output: String) {
    seen.arguments = arguments
    if status == 0, let index = arguments.firstIndex(of: "-o") {
      try answer.write(toFile: arguments[index + 1], atomically: true, encoding: .utf8)
    }
    return (status, output)
  }
}

@Suite struct CodexProviderTests {
  let tasks = [
    TaskText(id: "a", title: "Call the dentist"), TaskText(id: "b", title: "Ring dentist to book"),
    TaskText(id: "c", title: "Pay invoice for Acme"),
  ]

  @Test func estimatesRunCodexWithModelEffortAndSchema() async throws {
    let fake = FakeCodex(
      answer: """
        ```json
        {"estimates":[{"id":"a","min":5,"likely":10,"max":20},{"id":"c","min":30,"likely":3,"max":10},
        {"id":"zzz","min":1,"likely":2,"max":3},{"id":"b","min":0,"likely":0,"max":0}]}
        ```
        """)
    let provider = CodexProvider(
      model: .terraLow, executable: URL(fileURLWithPath: "/bin/codex"), runner: fake)
    let result = try await provider.estimate(tasks)
    // Unordered ranges are sorted, unknown ids and all-zero answers are dropped.
    #expect(
      result == [
        "a": EstimateRange(min: 5, likely: 10, max: 20),
        "c": EstimateRange(min: 3, likely: 10, max: 30),
      ])
    let args = fake.seen.arguments
    #expect(
      Array(args.prefix(6)) == [
        "exec", "--skip-git-repo-check", "--ephemeral", "-m", "gpt-6.1-terra", "-c",
      ])
    #expect(args.contains("model_reasoning_effort=low") && args.contains("--output-schema"))
    #expect(args.last?.contains("c: Pay invoice for Acme") == true)
  }

  @Test func codexRunsWithoutTheOwnersConfigWebOrWriteAccess() async throws {
    let fake = FakeCodex(answer: #"{"estimates":[]}"#)
    let provider = CodexProvider(executable: URL(fileURLWithPath: "/bin/codex"), runner: fake)
    _ = try await provider.estimate(tasks)
    let args = fake.seen.arguments
    func value(after flag: String) -> String? {
      args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
    }
    #expect(args.contains("--ignore-user-config") && args.contains("--ignore-rules"))
    #expect(value(after: "--sandbox") == "read-only")
    #expect(args.contains(#"web_search="disabled""#))
    // The working directory is the call's own empty folder, not the app's (often "/").
    let schema = try #require(value(after: "--output-schema"))
    #expect(value(after: "-C") == URL(fileURLWithPath: schema).deletingLastPathComponent().path)
  }

  @Test func estimatesOverAWeekAreDropped() async throws {
    let fake = FakeCodex(
      answer:
        #"{"estimates":[{"id":"a","min":10,"likely":20,"max":10081},{"id":"b","min":60,"likely":600,"max":10080}]}"#
    )
    let provider = CodexProvider(executable: URL(fileURLWithPath: "/bin/codex"), runner: fake)
    #expect(
      try await provider.estimate(tasks) == ["b": EstimateRange(min: 60, likely: 600, max: 10080)])
  }

  @Test func duplicateGroupsKeepOnlyRealGroups() async throws {
    let fake = FakeCodex(
      answer: #"{"duplicate_groups":[["a","b","a"],["c"],["b","c"],["x","y"]]}"#)
    let provider = CodexProvider(executable: URL(fileURLWithPath: "/bin/codex"), runner: fake)
    // "b" is already grouped, so ["b","c"] shrinks to ["c"] and is dropped.
    #expect(try await provider.duplicateGroups(tasks) == [["a", "b"]])
  }

  @Test func signedOutCodexExplainsWhatToDo() async {
    let fake = FakeCodex(
      answer: "", status: 1, output: "Error: not logged in. Please run codex login")
    let provider = CodexProvider(executable: URL(fileURLWithPath: "/bin/codex"), runner: fake)
    await #expect {
      try await provider.estimate(tasks)
    } throws: { error in
      "\(error)".contains("codex login")
    }
  }

  /// A reply whose last "}" comes before its first "{" is unreadable, not a crash.
  @Test func aReplyWithBracesBackToFrontIsABadResponse() {
    #expect {
      try ModelJSON.decode(ModelJSON.Estimates.self, from: "} sorry {")
    } throws: { error in
      if case IntelligenceError.badResponse = error { return true }
      return false
    }
  }

  /// More output than a pipe holds (64 KB on Linux and macOS) must not stop the command from
  /// exiting. Waits at most 30 seconds, so a deadlock fails the test instead of hanging it.
  @Test func processRunnerReadsOutputLargerThanAPipe() async throws {
    final class Finished: @unchecked Sendable {
      let lock = NSLock()
      var value: Result<(status: Int32, output: String), any Error>?
    }
    let finished = Finished()
    let size = 300_000
    Task {
      let ran = await Result {
        try await ProcessRunner().run(
          URL(fileURLWithPath: "/bin/sh"),
          arguments: ["-c", "head -c \(size) /dev/zero | tr '\\0' a"])
      }
      finished.lock.withLock { finished.value = ran }
    }
    for _ in 0..<300 where finished.lock.withLock({ finished.value == nil }) {
      try await Task.sleep(nanoseconds: 100_000_000)
    }
    let ran = try #require(finished.lock.withLock { finished.value }).get()
    #expect(ran.status == 0)
    #expect(ran.output.count == size)
  }

  @Test func locateFindsCodexOnPathOrReportsMissing() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(CodexProvider.locate(environment: ["PATH": dir.path, "HOME": dir.path]) == nil)
    let binary = dir.appendingPathComponent("codex")
    try "#!/bin/sh\n".write(to: binary, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
    #expect(
      CodexProvider.locate(environment: ["PATH": dir.path, "HOME": dir.path])?.path == binary.path)
  }
}
