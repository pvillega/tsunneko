import Foundation
import PropertyBased
import TaskPriorityCore
import Testing

/// Words that mean something to quick capture, mixed with plain words.
let captureWordGen = Gen<String>.oneOf(
  oneOf([
    "call", "Ana", "#alpha", "@home", "today", "fri", "9am", "at", "21:00", "due", "12.50", "-",
    "•",
  ]).eraseToAny(),
  Gen.letterOrNumber.string(of: 1...6).eraseToAny())

@Suite struct CaptureInvariants {
  @Test("CAPTURE-1 · R3-Q4: a pasted list gives one item per line and loses no words")
  func pastedListKeepsEveryLineAndWord() async {
    let reach = Reach()
    let parser = CaptureParser(calendar: Calendar(identifier: .gregorian), areas: [], projects: [])
    let now = Date(timeIntervalSince1970: 1_797_000_000)
    await propertyCheck(count: 1000, input: captureWordGen.array(of: 1...6).array(of: 1...4)) {
      lines in
      let text = lines.map { $0.joined(separator: " ") }
      let parses = parser.parseList(text.joined(separator: "\n"), now: now)
      #expect(
        parses.count == text.count,
        "CAPTURE-1 · R3-Q4: \(text.count) lines gave \(parses.count) items")
      var states: Set<String> = []
      if text.count > 1 { states.insert("several lines") }
      for (parse, line) in zip(parses, lines) {
        if !parse.recognized.isEmpty { states.insert("recognized a phrase") }
        let kept = Set(
          parse.title.split(separator: " ").map(String.init)
            + parse.recognized.flatMap { $0.split(separator: " ").map(String.init) })
        // List bullets at the start of a line are removed by design; `due` and `at` are grammar.
        let words = line.drop { ["-", "*", "•"].contains($0) }
        if words.count < line.count { states.insert("bulleted line") }
        for word in words where !["due", "at"].contains(word.lowercased()) {
          #expect(kept.contains(word), "CAPTURE-1 · R3-Q4: '\(word)' vanished from '\(line)'")
        }
      }
      reach.record(states)
    }
    for shortfall in reach.shortfalls(
      after: 1000, ["several lines": 0.3, "recognized a phrase": 0.2, "bulleted line": 0.1])
    {
      Issue.record("CAPTURE inputs: \(shortfall)")
    }
  }
}
