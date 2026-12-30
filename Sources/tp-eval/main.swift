import Foundation
import TaskPriorityCodex
import TaskPriorityCore
import TaskPriorityIntelligence

// Runs the model-comparison fixture through the app's own providers (plan M6 exit check).
//   swift run tp-eval docs/research/model-eval/tasks.json [codex-sol-low|codex-terra-low|apple-duplicates]
// Scores duplicates against `dup_group` and estimates against `prior` and the December cloud consensus
// in docs/research/model-eval/out/.
//   swift run tp-eval docs/research/model-eval/same-day.json apple-same-day
// Scores onboarding's same-day propagation; exits 0 only when it passes the bar in the fixture.

struct SameDayFixture: Decodable {
  struct Case: Decodable {
    let id: String
    let classified: String
    let kind: String
    let candidate: String
    let same: Bool
  }
  let cases: [Case]
}

/// Pass: no false positives (a wrong class is worse than none) and at least 80% of true pairs.
func runSameDay(_ url: URL) async throws -> Never {
  let cases = try JSONDecoder().decode(SameDayFixture.self, from: Data(contentsOf: url)).cases
  #if canImport(FoundationModels)
    guard #available(macOS 26, *), AppleSameDayMatcher.isAvailable else {
      print("Apple Intelligence is not available on this Mac (virtual Macs are not eligible).")
      exit(2)
    }
    let start = Date()
    var falsePositives: [String] = []
    var missed: [String] = []
    for item in cases {
      let said = try await AppleSameDayMatcher().isSameOccasion(
        item.classified, kind: item.kind, candidate: item.candidate)
      if said && !item.same { falsePositives.append(item.id) }
      if !said && item.same { missed.append(item.id) }
    }
    let truePairs = cases.filter(\.same).count
    let found = truePairs - missed.count
    let passed = falsePositives.isEmpty && Double(found) >= 0.8 * Double(truePairs)
    print(
      """
      mode: apple-same-day
      same occasion found: \(found)/\(truePairs), missed: \(missed)
      false positives: \(falsePositives.count) \(falsePositives)
      \(String(format: "seconds: %.1f", Date().timeIntervalSince(start)))
      result: \(passed ? "PASS" : "FAIL") (needs 0 false positives and at least 80% found)
      """)
    exit(passed ? 0 : 1)
  #else
    print("Foundation Models is not available here (\(cases.count) cases not run)")
    exit(2)
  #endif
}

struct Fixture: Decodable {
  struct Task: Decodable {
    let id: String
    let title: String
    /// Only tasks that have duplicates carry a group.
    let dupGroup: String?
    let prior: [Int]?
    enum CodingKeys: String, CodingKey {
      case id, title, prior
      case dupGroup = "dup_group"
    }
  }
  let tasks: [Task]
}

struct CloudResult: Decodable {
  struct Item: Decodable {
    let id: String
    let likely: Int
  }
  let estimates: [Item]
}

func scoreDuplicates(_ groups: [[String]], fixture: Fixture) -> (
  found: Int, total: Int, falsePositives: Int
) {
  let grouped = fixture.tasks.filter { $0.dupGroup != nil }
  let truth = Dictionary(grouping: grouped, by: { $0.dupGroup! }).filter { $0.value.count > 1 }
  let groupOf = Dictionary(uniqueKeysWithValues: grouped.map { ($0.id, $0.dupGroup!) })
  var falsePositives = 0
  var found = Set<String>()
  for group in groups {
    // An id without a group is a singleton, so grouping it with anything is a false positive.
    let letters = Set(group.compactMap { groupOf[$0] })
    if letters.count == 1, group.allSatisfy({ groupOf[$0] != nil }), let letter = letters.first,
      truth[letter] != nil
    {
      if Set(group) == Set(truth[letter]!.map(\.id)) { found.insert(letter) }
    } else {
      falsePositives += 1
    }
  }
  return (found.count, truth.count, falsePositives)
}

let args = CommandLine.arguments.dropFirst()
let path = args.first ?? "docs/research/model-eval/tasks.json"
let mode = args.dropFirst().first ?? "codex-sol-low"
if mode == "apple-same-day" {
  try await runSameDay(URL(fileURLWithPath: path))
}
let fixtureURL = URL(fileURLWithPath: path)
let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: fixtureURL))
let texts = fixture.tasks.map { TaskText(id: $0.id, title: $0.title) }

var report: [String] = ["mode: \(mode)"]
let start = Date()
switch mode {
case "codex-sol-low", "codex-terra-low":
  guard let codex = CodexProvider.locate() else {
    print("codex is not installed")
    exit(2)
  }
  let provider = CodexProvider(
    model: mode == "codex-sol-low" ? .solLow : .terraLow, executable: codex)
  let estimates = try await provider.estimate(texts)
  let estimateSeconds = Date().timeIntervalSince(start)
  let groups = try await provider.duplicateGroups(texts)
  let dupSeconds = Date().timeIntervalSince(start) - estimateSeconds

  let withPrior = fixture.tasks.filter { $0.prior != nil }
  let inBand = withPrior.filter { task in
    guard let e = estimates[task.id], let prior = task.prior else { return false }
    return e.likely >= prior[0] && e.likely <= prior[1]
  }.count
  // Consensus: median likely of the December cloud runs.
  let outDir = fixtureURL.deletingLastPathComponent().appendingPathComponent("out")
  var cloud: [String: [Int]] = [:]
  for file
    in (try? FileManager.default.contentsOfDirectory(at: outDir, includingPropertiesForKeys: nil))
    ?? []
  {
    guard let text = try? String(contentsOf: file, encoding: .utf8),
      let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
      let result = try? JSONDecoder().decode(CloudResult.self, from: Data(text[start...end].utf8))
    else { continue }
    for item in result.estimates { cloud[item.id, default: []].append(item.likely) }
  }
  let offByTwo = fixture.tasks.filter { task in
    guard let e = estimates[task.id], let values = cloud[task.id]?.sorted(), !values.isEmpty else {
      return false
    }
    let median = Double(values[values.count / 2])
    return Double(e.likely) > 2 * median || Double(e.likely) < median / 2
  }.map(\.id)
  let dup = scoreDuplicates(groups, fixture: fixture)
  report += [
    "estimates: \(estimates.count)/\(fixture.tasks.count) returned, \(inBand)/\(withPrior.count) in prior band, more than 2x off cloud consensus: \(offByTwo.count) \(offByTwo)",
    "duplicates: \(dup.found)/\(dup.total) groups found, \(dup.falsePositives) false positive groups",
    String(format: "seconds: estimates %.1f, duplicates %.1f", estimateSeconds, dupSeconds),
    "groups: \(groups)",
  ]
case "apple-duplicates":
  #if canImport(FoundationModels)
    if #available(macOS 26, *) {
      let groups = try await AppleDuplicateFinder().duplicateGroups(texts)
      let dup = scoreDuplicates(groups, fixture: fixture)
      report += [
        "duplicates: \(dup.found)/\(dup.total) groups found, \(dup.falsePositives) false positive groups",
        String(format: "seconds: %.1f", Date().timeIntervalSince(start)),
        "groups: \(groups)",
      ]
    }
  #else
    print("Foundation Models is not available here")
    exit(2)
  #endif
default:
  print("unknown mode \(mode)")
  exit(2)
}
print(report.joined(separator: "\n"))
