import Foundation

/// Lines keyed by the event they react to.
public typealias GuideLines = [GuideTrigger: [GuideLine]]

/// A mascot as data: who it is and its own lines. Each mascot is a folder under `Packs/` with a
/// `pack.json`; its art is named after its id. Adding a mascot needs no code. The format is
/// described in `docs/mascot-packs.md`.
public struct GuidePack: Codable, Sendable, Identifiable {
  public enum Intensity: String, Codable, Sendable { case gentle, balanced, strict }

  /// Groups the mascot picker, in this order.
  public enum Theme: String, CaseIterable, Codable, Sendable {
    case classic, colour, seasonal, animal
  }

  public var id: String
  public var name: String
  public var theme: Theme
  /// A sentence describing how the mascot talks, shown in Settings.
  public var tone: String
  public var intensity: Intensity
  /// This mascot's own lines; the engine pools them with the generic lines.
  public var lines: GuideLines

  /// The asset catalog image for a mood, or the full-body image for nil.
  public func image(_ mood: GuideMood?) -> String { "\(id)-\(mood?.rawValue ?? "idle")" }

  /// Every mascot bundled with the app, by theme and then name.
  public static func bundled() throws -> [GuidePack] {
    guard let packs = packsFolder else { return [] }
    let files = try FileManager.default.contentsOfDirectory(
      at: packs, includingPropertiesForKeys: nil
    ).map { $0.appendingPathComponent("pack.json") }
      // A folder without a pack, such as one left empty, is not a mascot.
      .filter { FileManager.default.fileExists(atPath: $0.path) }
    let all = try files.map {
      try JSONDecoder().decode(GuidePack.self, from: Data(contentsOf: $0))
    }
    let order = { (pack: GuidePack) in Theme.allCases.firstIndex(of: pack.theme)! }
    return all.sorted { (order($0), $0.name) < (order($1), $1.name) }
  }

  /// The seasonal outfits in `packs` grouped by the guide they dress, in the order of `packs`.
  /// An outfit's id is its guide's id and an occasion (`fox-christmas`, `tsunneko-red-christmas`),
  /// so its guide is the other mascot with the longest id it starts with.
  public static func outfitsByGuide(_ packs: [GuidePack]) -> [(
    guide: GuidePack, outfits: [GuidePack]
  )] {
    let guides = packs.filter { $0.theme != .seasonal }
    let outfits = packs.filter { $0.theme == .seasonal }
    let guideOf = { (outfit: GuidePack) in
      guides.filter { outfit.id.hasPrefix("\($0.id)-") }.max { $0.id.count < $1.id.count }?.id
    }
    return guides.map { guide in (guide, outfits.filter { guideOf($0) == guide.id }) }
      .filter { !$0.outfits.isEmpty }
  }

  /// The lines every mascot can say, from `Packs/generic.json`.
  public static func generic() throws -> GuideLines {
    struct File: Codable { var lines: GuideLines }
    guard let url = packsFolder?.appendingPathComponent("generic.json") else { return [:] }
    return try JSONDecoder().decode(File.self, from: Data(contentsOf: url)).lines
  }

  private static var packsFolder: URL? {
    Bundle.module.url(forResource: "Packs", withExtension: nil)
  }

  /// What is wrong with this mascot's own lines, in words; empty when it can ship.
  public var problems: [String] { Self.problems(lines, prefix: "\(id).") }

  /// What is wrong with a set of lines: every event needs one, ids carry `prefix` and are
  /// unique, braces close, and placeholders and tags are ones the event fills.
  public static func problems(_ lines: GuideLines, prefix: String) -> [String] {
    var problems: [String] = []
    var ids = Set<String>()
    for trigger in GuideTrigger.allCases {
      let lines = lines[trigger] ?? []
      if lines.isEmpty { problems.append("\(trigger.rawValue) has no lines") }
      for line in lines {
        if !ids.insert(line.id).inserted { problems.append("line id \(line.id) is used twice") }
        if !line.id.hasPrefix(prefix) {
          problems.append("line id \(line.id) does not start with \"\(prefix)\"")
        }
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

  /// `text` with each `{name}` placeholder that `values` has replaced, in one pass, so a value
  /// that itself contains `{name}` stays as it is.
  func filled(with values: [String: String]) -> String {
    var result = ""
    var rest = Substring(text)
    while let close = rest.firstIndex(of: "}") {
      if let open = rest[..<close].lastIndex(of: "{") {
        result += rest[..<open]
        result +=
          values[String(rest[rest.index(after: open)..<close])] ?? String(rest[open...close])
      } else {
        result += rest[...close]
      }
      rest = rest[rest.index(after: close)...]
    }
    return result + rest
  }
}
