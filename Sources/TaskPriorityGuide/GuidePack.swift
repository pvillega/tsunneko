import Foundation

/// A mascot as data: its lines, tone and art. Each pack is a folder under `Packs/` with a
/// `pack.json`; adding a mascot needs no code.
public struct GuidePack: Codable, Sendable, Identifiable {
  public enum Intensity: String, Codable, Sendable { case gentle, balanced, strict }

  public var id: String
  public var name: String
  /// A sentence describing how the mascot talks, shown in Settings.
  public var tone: String
  public var intensity: Intensity
  /// Image names for each mood plus `idle`, delivered with the art.
  public var art: [String: String]
  public var lines: [GuideTrigger: [GuideLine]]

  /// Every pack bundled with the app, by folder name.
  public static func bundled() throws -> [GuidePack] {
    guard let packs = Bundle.module.url(forResource: "Packs", withExtension: nil) else { return [] }
    let folders = try FileManager.default.contentsOfDirectory(
      at: packs, includingPropertiesForKeys: nil
    ).sorted { $0.lastPathComponent < $1.lastPathComponent }
    return try folders.map { folder in
      try JSONDecoder().decode(
        GuidePack.self, from: Data(contentsOf: folder.appendingPathComponent("pack.json")))
    }
  }

  /// What is wrong with the pack, in words; empty when it can ship.
  public var problems: [String] {
    var problems: [String] = []
    for mood in GuideMood.allCases.map(\.rawValue) + ["idle"] where art[mood] == nil {
      problems.append("art has no \"\(mood)\" image")
    }
    var ids = Set<String>()
    for trigger in GuideTrigger.allCases {
      let lines = lines[trigger] ?? []
      if lines.count < 3 {
        problems.append("\(trigger.rawValue) has \(lines.count) lines; it needs at least 3")
      }
      for line in lines {
        if !ids.insert(line.id).inserted { problems.append("line id \(line.id) is used twice") }
        guard let placeholders = line.placeholders else {
          problems.append("\(line.id) has an unclosed brace")
          continue
        }
        for name in placeholders.subtracting(trigger.placeholders).sorted() {
          problems.append("\(line.id) uses {\(name)}, which \(trigger.rawValue) never fills")
        }
        for tag in line.tags.subtracting(trigger.tags).sorted() {
          problems.append(
            "\(line.id) waits for tag \"\(tag)\", which \(trigger.rawValue) never sets")
        }
      }
    }
    return problems
  }
}

public struct GuideLine: Codable, Hashable, Sendable {
  /// Stable across edits, so the no-repeat memory keeps working when wording changes.
  public var id: String
  /// The line, with `{name}` placeholders filled from the app's state.
  public var text: String
  public var mood: GuideMood
  /// Tags that must all be set for this line to show, such as `milestone`.
  public var when: [String]?

  var tags: Set<String> { Set(when ?? []) }

  /// The `{name}` placeholders in `text`, or nil when a brace is not closed.
  var placeholders: Set<String>? {
    var names = Set<String>()
    var rest = Substring(text)
    while let open = rest.firstIndex(of: "{") {
      guard !rest[..<open].contains("}"), let close = rest[open...].firstIndex(of: "}") else {
        return nil
      }
      names.insert(String(rest[rest.index(after: open)..<close]))
      rest = rest[rest.index(after: close)...]
    }
    return rest.contains("}") ? nil : names
  }

  func filled(with values: [String: String]) -> String {
    values.reduce(text) { text, value in
      text.replacingOccurrences(of: "{\(value.key)}", with: value.value)
    }
  }
}
