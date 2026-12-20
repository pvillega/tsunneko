import SwiftUI
import TaskPriorityCore

extension StatsTable {
  @ViewBuilder var pickRows: some View {
    ForEach(PickOutcome.allCases.dropFirst(), id: \.self) { outcome in
      row(label(outcome), ratio("picks.\(outcome.rawValue)", "picks.shown"), part: true)
    }
    reasonRows("Plan order", prefix: "picks.planOrder")
    reasonRows("Cue", prefix: "picks.cueDue")
    reasonRows("Starvation guard", prefix: "picks.starving")
    ForEach(ActionSource.allCases, id: \.self) { source in
      let prefix = "picks.source.\(source.rawValue)"
      let outcomes = PickOutcome.allCases.filter { hasCount("\(prefix).\($0.rawValue)") }
      if !outcomes.isEmpty {
        section(title(source))
        ForEach(outcomes, id: \.self) { outcome in
          row(label(outcome), count("\(prefix).\(outcome.rawValue)"), part: true)
        }
      }
    }
  }

  private func hasCount(_ id: String) -> Bool {
    (report.value(id) ?? 0) > 0 || (report.previousValue(id) ?? 0) > 0
  }

  @ViewBuilder private func reasonRows(_ title: LocalizedStringKey, prefix: String) -> some View {
    if hasCount("\(prefix).shown") {
      row(title, count("\(prefix).shown"))
      ForEach(PickOutcome.allCases, id: \.self) { outcome in
        row(label(outcome), ratio("\(prefix).\(outcome.rawValue)", "\(prefix).shown"), part: true)
      }
    }
  }

  private func label(_ outcome: PickOutcome) -> LocalizedStringKey {
    switch outcome {
    case .finished: "Finished"
    case .snoozed: "Snoozed"
    case .dropped: "Dropped"
    case .swappedAway: "Swapped away"
    case .sentBack: "Sent back to Inbox"
    }
  }

  private func title(_ source: ActionSource) -> LocalizedStringKey {
    switch source {
    case .now: "Pick actions in Now"
    case .today: "Pick actions in Today"
    case .inbox: "Pick actions in Inbox"
    case .mcp: "Pick actions via MCP"
    case .board: "Pick actions on the board"
    case .review: "Pick actions during rituals"
    case .reminders: "Pick actions in Reminders"
    }
  }
}
