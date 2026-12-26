import SwiftUI
import TaskPriorityCore
import TaskPriorityStore

/// The projects board (C7): one column per active project, by share, showing what waits and
/// where the week's time went, so starving projects are visible (Q11).
struct BoardView: View {
  let model: AppModel

  var body: some View {
    // Read so the board redraws after every sync or change, not only once a minute.
    let _ = model.revision
    TimelineView(.everyMinute) { timeline in
      if let context = try? model.engineContext(now: timeline.now) {
        let starving = Set(context.starvingProjects.map(\.id))
        let columns = context.projects.filter { $0.status == .active }
          .map { project -> (Project, Area?) in
            (project, context.areas.first { $0.id == project.areaID })
          }
          .sorted {
            ($0.0.share * ($0.1?.weeklyHours ?? 0)) > ($1.0.share * ($1.1?.weeklyHours ?? 0))
          }
        ScrollView(.horizontal) {
          HStack(alignment: .top, spacing: 12) {
            ForEach(columns, id: \.0.id) { project, area in
              column(project, area: area, context: context, starving: starving.contains(project.id))
            }
          }
          .padding(16)
        }
      }
    }
    .frame(minWidth: 640, minHeight: 420)
  }

  func column(_ project: Project, area: Area?, context: EngineContext, starving: Bool) -> some View
  {
    let tasks = context.tasks.filter { $0.projectID == project.id && $0.status == .next }
      .sorted(by: EngineContext.planOrder)
    let eligible = tasks.filter(context.isEligibleNow)
    let plannedMinutes = project.share * (area?.weeklyHours ?? 0) * 60
    let doneMinutes = Double(context.minutesWorkedThisWeek[project.id] ?? 0)
    return VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .top, spacing: 8) {
        if let area { SymbolTile(systemName: area.kind.symbol, color: area.kind.tint, size: 24) }
        VStack(alignment: .leading, spacing: 0) {
          // Two lines kept for every name, so the rows below line up across columns.
          Text(project.name).font(.headline).lineLimit(2, reservesSpace: true)
          Text(area?.name ?? "").font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        if starving {
          Text("behind").font(.caption.weight(.semibold)).foregroundStyle(.orange)
        }
      }
      ProgressView(value: min(doneMinutes, plannedMinutes), total: max(plannedMinutes, 1))
        .tint(starving ? .orange : .accentColor)
      Text(
        "\(Text(hours(doneMinutes)).font(.number(18))) of \(hours(plannedMinutes)) h this week"
      )
      .font(.number(12, weight: .semibold))
      Text(lastWorked(context.lastWorked[project.id])).font(.caption).foregroundStyle(.secondary)
      Text("\(eligible.count) of \(tasks.count) actionable now").font(.caption)
      Divider()
      ForEach(tasks.prefix(6)) { task in
        Text(task.title).font(.callout).lineLimit(2)
          .foregroundStyle(context.isEligibleNow(task) ? .primary : .secondary)
      }
      if tasks.isEmpty { Text("No next action").font(.callout).foregroundStyle(.red) }
      // Reminders imported into the inbox keep their project; say so rather than look empty.
      let inbox = context.tasks.filter { $0.projectID == project.id && $0.status == .inbox }.count
      if inbox > 0 {
        Text("\(inbox) in the inbox to clarify").font(.caption).foregroundStyle(.secondary)
      }
      Spacer(minLength: 0)
      if starving {
        Button("Swap to this project") { model.swap(to: project.id, source: .board) }
          .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
      }
    }
    .frame(width: 196, alignment: .topLeading)
    .frame(minHeight: 296, alignment: .top)
    .card(tint: starving ? .orange : area?.kind.tint ?? .accentColor)
  }

  func hours(_ minutes: Double) -> String {
    minutes < 600 ? String(format: "%.1f", minutes / 60) : "\(Int(minutes / 60))"
  }
}

/// When a project was last worked on, relative to the app's clock rather than the wall clock.
func lastWorked(_ date: Date?) -> String {
  guard let date else { return "Not worked on yet" }
  let formatter = RelativeDateTimeFormatter()
  formatter.dateTimeStyle = .named
  return "Last worked \(formatter.localizedString(for: date, relativeTo: AppClock.now))"
}
