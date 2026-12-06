// Apple on-device model evaluation: task estimates + inbox de-duplication.
// Scratch harness, not app code. Run on the M5 Pro (macOS 27):
//   swiftc -parse-as-library -O AFMEval.swift -o afm-eval && ./afm-eval tasks.json > afm.json
import Foundation
import FoundationModels
import NaturalLanguage

struct TaskItem: Decodable { let id: String; let title: String }
struct TaskFile: Decodable { let tasks: [TaskItem] }

@Generable struct Estimate {
    @Guide(description: "Fastest realistic duration in minutes") var minMinutes: Int
    @Guide(description: "Most likely duration in minutes") var likelyMinutes: Int
    @Guide(description: "Slow but realistic duration in minutes") var maxMinutes: Int
}

@Generable struct Verdict {
    @Guide(description: "true only if both items describe the same real-world action")
    var duplicate: Bool
}

@main struct AFMEval {
    static func main() async throws {
        let model = SystemLanguageModel.default
        guard case .available = model.availability else {
            FileHandle.standardError.write("model unavailable: \(model.availability)\n".data(using: .utf8)!)
            exit(1)
        }
        let path = CommandLine.arguments.dropFirst().first ?? "tasks.json"
        let tasks = try JSONDecoder().decode(TaskFile.self, from: Data(contentsOf: URL(fileURLWithPath: path))).tasks
        var out: [String: Any] = ["variant": "\(model)"]

        // 1. Estimates: one fresh session per task keeps the 4-8K context small.
        var estimates: [[String: Any]] = []
        let t0 = Date()
        for t in tasks {
            let s = LanguageModelSession(instructions: "Estimate how long one person needs to complete a personal or work task. Answer in minutes.")
            let e = try await s.respond(to: "Task: \(t.title)", generating: Estimate.self).content
            estimates.append(["id": t.id, "min": e.minMinutes, "likely": e.likelyMinutes, "max": e.maxMinutes])
        }
        out["estimates"] = estimates
        out["estimateSeconds"] = Date().timeIntervalSince(t0)

        // 2. De-dup: embeddings pick candidate pairs, the model confirms each.
        let emb = NLEmbedding.sentenceEmbedding(for: .english)
        var candidates: [(TaskItem, TaskItem, Double)] = []
        for i in tasks.indices { for j in tasks.indices where j > i {
            if let d = emb?.distance(between: tasks[i].title, and: tasks[j].title), d < 1.0 {
                candidates.append((tasks[i], tasks[j], d))
            }
        }}
        var pairs: [[String: Any]] = []
        for (a, b, d) in candidates {
            let s = LanguageModelSession(instructions: "Decide whether two inbox items are duplicates of the same task. Different people, clients or documents mean not duplicates.")
            let v = try await s.respond(to: "A: \(a.title)\nB: \(b.title)", generating: Verdict.self).content
            pairs.append(["a": a.id, "b": b.id, "distance": d, "duplicate": v.duplicate])
        }
        out["candidatePairs"] = pairs
        let data = try JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])
        print(String(data: data, encoding: .utf8)!)
    }
}
