import SwiftUI
import TaskPriorityCore

/// Today (C10, R2-Q4): today's calendar, then each project's next tasks, to spot parallel work.
struct TodayPane: View {
  let model: AppModel

  var body: some View {
    TimelineView(.everyMinute) { timeline in
      if let today = model.todayView(at: timeline.date) {
        ScrollView {
          VStack(alignment: .leading, spacing: 10) {
            if !today.allDay.isEmpty { AllDayStrip(model: model, events: today.allDay) }
            if !today.commitments.isEmpty {
              VStack(alignment: .leading, spacing: 3) {
                Text("Calendar").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(Array(today.commitments.enumerated()), id: \.offset) { _, item in
                  CommitmentRow(model: model, commitment: item, now: timeline.date)
                }
              }
            }
            ForEach(Array(today.groups.enumerated()), id: \.offset) { _, group in
              VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                  Text(group.project?.name ?? "\(group.area.name) · single actions")
                    .font(.caption.weight(.semibold))
                  if group.isStarving {
                    Text("waiting").font(.caption2).foregroundStyle(.orange)
                  }
                }
                ForEach(group.tasks) { task in
                  HStack {
                    Text(task.title).lineLimit(1)
                    Spacer()
                    if let estimate = task.estimate {
                      Text("\(estimate.likely) min").font(.caption).foregroundStyle(.secondary)
                    }
                    Button {
                      model.complete(task.id)
                    } label: {
                      Image(systemName: "checkmark.circle")
                    }
                    .buttonStyle(.borderless)
                  }
                  .font(.callout)
                }
              }
            }
            if today.commitments.isEmpty && today.groups.isEmpty {
              Text("Nothing planned for today.").foregroundStyle(.secondary)
            }
          }
        }
        // A scroll view in a menu-bar window shrinks to nothing without a minimum height.
        .frame(minHeight: 280, maxHeight: 420)
      }
    }
  }
}

struct CommitmentRow: View {
  let model: AppModel
  let commitment: Commitment
  let now: Date

  var body: some View {
    HStack {
      Text(start.formatted(date: .omitted, time: .shortened))
        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        .frame(width: 60, alignment: .leading)
      Text(commitment.title).lineLimit(1)
      Spacer()
      switch commitment {
      case .event(let event):
        Button("Done") { model.mark(event, .done) }.controlSize(.mini)
        Button("Skip") { model.mark(event, .skipped) }.controlSize(.mini)
      case .appointment(let task):
        Button("Done") { model.complete(task.id) }.controlSize(.mini)
      }
    }
    .font(.callout)
    .opacity(end < now ? 0.5 : 1)
  }

  var start: Date {
    switch commitment {
    case .event(let event): event.start
    case .appointment(let task): task.time ?? now
    }
  }

  var end: Date {
    switch commitment {
    case .event(let event): event.end
    case .appointment(let task): (task.time ?? now).addingTimeInterval(1800)
    }
  }
}
