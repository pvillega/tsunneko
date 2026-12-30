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

package enum ModelJSON {
  /// Decodes JSON from a model's reply, tolerating Markdown code fences and text around the object.
  package static func decode<T: Decodable>(_ type: T.Type, from text: String) throws -> T {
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

  package struct Estimates: Codable {
    struct Item: Codable {
      var id: String
      var min: Int
      var likely: Int
      var max: Int
    }
    var estimates: [Item]
  }

  package struct Duplicates: Codable {
    var duplicateGroups: [[String]]
    enum CodingKeys: String, CodingKey { case duplicateGroups = "duplicate_groups" }
  }

  /// Keeps estimates for known ids, ordering each range so min ≤ likely ≤ max and dropping negatives.
  package static func ranges(_ estimates: Estimates, known: Set<String>) -> [String: EstimateRange]
  {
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
  package static func groups(_ duplicates: Duplicates, known: Set<String>) -> [[String]] {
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
