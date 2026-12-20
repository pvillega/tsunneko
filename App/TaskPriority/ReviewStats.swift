import SwiftUI
import TaskPriorityCore
import TaskPriorityStore

struct ReviewStats: View {
  let model: AppModel
  let period: StatPeriodKind

  var body: some View {
    let annual = period == .year
    let report = model.statsReport(period, offset: annual ? -1 : 0, at: model.clock)
    RitualSection(
      annual ? String(localized: "Last review year") : String(localized: "This week so far"),
      systemImage: "chart.bar", tint: .indigo
    ) {
      if let report, let done = report.value("tasks.done") {
        VStack(alignment: .leading, spacing: 4) {
          HStack {
            Text("^[\(Int(done)) task](inflect: true) done").fontWeight(.medium)
            Spacer()
            Text(
              report.current.lowerBound.start(
                in: .current)..<report.current.upperBound.start(in: .current),
              format: .interval.day().month().year()
            )
            .font(.caption).foregroundStyle(.secondary)
          }
          if annual, let achieved = report.value("goals.achieved") {
            Text("^[\(Int(achieved)) goal](inflect: true) achieved")
          } else if let planned = report.value("weeklyPlan.planned"),
            let kept = report.value("weeklyPlan.kept"),
            let outside = report.value("weeklyPlan.unplanned")
          {
            Text(
              "\(Int(kept)) of \(Int(planned)) planned tasks done · \(Int(outside)) outside the plan"
            )
          }
        }
        .monospacedDigit()
      } else {
        Text("No stats for this period yet.").foregroundStyle(.secondary)
      }
    }
  }
}
