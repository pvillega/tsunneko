import SwiftUI
import TaskPriorityCore

/// Today (C10, R2-Q4): time left, today's calendar, then each project's next tasks,
/// to spot parallel work.
struct TodayPane: View {
  let model: AppModel

  var body: some View {
    TimelineView(.everyMinute) { context in
      if let today = model.todayView(at: context.now) {
        let timeline = model.timeline(at: context.now)
        ScrollView {
          VStack(alignment: .leading, spacing: 8) {
            Text(context.now.formatted(.dateTime.weekday(.wide).day().month(.wide)))
              .font(Meridian.title(26)).tracking(-0.5)
              .padding(.bottom, 4)
            if let timeline {
              TodayStats(timeline: timeline, planned: planned(today))
              DayStrip(timeline: timeline, showsHours: false)
            }
            if !today.allDay.isEmpty { AllDayStrip(model: model, events: today.allDay) }
            if !today.commitments.isEmpty {
              GroupHeader(title: "Calendar", systemImage: "calendar")
              VStack(spacing: 0) {
                ForEach(Array(today.commitments.enumerated()), id: \.offset) { index, item in
                  if index > 0 { Divider().padding(.leading, 60) }
                  CommitmentRow(
                    model: model, commitment: item, now: context.now,
                    isNext: timeline?.next?.commitment == item)
                }
              }
              .group()
            }
            ForEach(Array(today.groups.enumerated()), id: \.offset) { _, group in
              GroupHeader(
                title: group.project?.name ?? "\(group.area.name) · single actions",
                systemImage: group.area.kind.symbol, tint: group.area.kind.tint
              ) {
                ShareStatus(group: group)
              }
              .padding(.top, 4)
              VStack(spacing: 0) {
                ForEach(Array(group.tasks.enumerated()), id: \.element.id) { index, task in
                  if index > 0 { Divider().padding(.leading, 38) }
                  TaskRow(model: model, task: task)
                }
              }
              .group()
            }
            if today.commitments.isEmpty && today.groups.isEmpty {
              Text("Nothing planned for today.").foregroundStyle(.secondaryText)
            }
          }
        }
        // A scroll view in a menu-bar window shrinks to nothing without a minimum height.
        // Without a trackpad macOS draws a full-size scroll bar, black on the panel's glass.
        .scrollIndicators(.never)
        .frame(minHeight: 280, maxHeight: 460)
      }
    }
  }

  func planned(_ today: TodayView) -> Int {
    today.groups.flatMap(\.tasks).compactMap { $0.estimate?.likely }.reduce(0, +)
  }
}

/// Free time left, time in meetings and how much of the free time today's tasks fill.
struct TodayStats: View {
  let timeline: DayTimeline
  let planned: Int

  var body: some View {
    let free = timeline.freeMinutesLeft
    let load = free > 0 ? Double(planned) / Double(free) : (planned > 0 ? 2 : 0)
    let loadColor: Color = load > 1 ? .red : load > 0.85 ? .orange : .green
    HStack(spacing: 6) {
      tile(value: compactDuration(free), label: "free today")
      tile(value: compactDuration(timeline.busyMinutes), label: "in meetings")
      VStack(alignment: .leading, spacing: 2) {
        HStack(alignment: .firstTextBaseline, spacing: 1) {
          Text("\(Int((load * 100).rounded()))").font(.number(22))
          Text("%").font(.number(12, weight: .semibold)).foregroundStyle(.secondaryText)
        }
        .foregroundStyle(.readable(loadColor))
        Text("planned load").font(.caption).foregroundStyle(.secondaryText)
        ProgressView(value: min(load, 1)).tint(loadColor).controlSize(.small)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .padding(.horizontal, 10).padding(.vertical, 8)
      .group()
    }
    .fixedSize(horizontal: false, vertical: true)
  }

  func tile(value: String, label: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(alignment: .firstTextBaseline, spacing: 1) {
        Text(value.dropLast()).font(.number(22))
        Text(String(value.last!)).font(.number(12, weight: .semibold)).foregroundStyle(
          .secondaryText)
      }
      Text(label).font(.caption).foregroundStyle(.secondaryText)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .padding(.horizontal, 10).padding(.vertical, 8)
    .group()
  }
}

/// "on share", "−1:20 behind" or "behind" on a project header.
struct ShareStatus: View {
  let group: TodayView.Group

  var body: some View {
    if let behind = group.minutesBehindShare, group.project != nil {
      if behind == 0 {
        Text("on share").foregroundStyle(.readable(.green))
      } else {
        Text("−\(behind / 60):\(String(format: "%02d", behind % 60)) behind")
          .foregroundStyle(
            group.isStarving ? AnyShapeStyle(.readable(.orange)) : AnyShapeStyle(.secondaryText))
      }
    } else if group.isStarving {
      Text("behind").foregroundStyle(.readable(.orange))
    }
  }
}

struct TaskRow: View {
  let model: AppModel
  let task: TaskItem

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "circle").font(.system(size: 14)).foregroundStyle(.tertiaryText)
      Text(task.title).lineLimit(1)
      Spacer()
      if let estimate = task.estimate {
        Text(compactDuration(estimate.likely))
          .font(.number(11.5, weight: .semibold)).foregroundStyle(.secondaryText)
      }
      Button("Done") { model.guideCompleted(task.id, source: .today) }
        .capsuleButton().buttonBorderShape(.capsule).controlSize(.mini)
    }
    .font(.callout)
    .padding(.horizontal, 10).frame(minHeight: 34)
  }
}

struct CommitmentRow: View {
  let model: AppModel
  let commitment: Commitment
  let now: Date
  var isNext = false

  var body: some View {
    HStack(spacing: 8) {
      Text(start.formatted(date: .omitted, time: .shortened))
        .font(.number(11.5, weight: .semibold)).foregroundStyle(.secondaryText)
        .lineLimit(1).fixedSize()
        .frame(minWidth: 42, alignment: .leading)
      RoundedRectangle(cornerRadius: 1.5).fill(isNext ? Color.orange : .orange.opacity(0.45))
        .frame(width: 3, height: 18)
      Text(commitment.title).lineLimit(1)
        .strikethrough(end < now)
      Spacer()
      if isNext, start > now {
        Text("in \(compactDuration(Int(start.timeIntervalSince(now) / 60)))")
          .font(.number(11.5, weight: .semibold)).foregroundStyle(.readable(.orange))
      } else if case .event(let event) = commitment, let travel = event.travelMinutes, start > now {
        Label(
          start.addingTimeInterval(-Double(travel) * 60).formatted(
            date: .omitted, time: .shortened),
          systemImage: "car.fill"
        )
        .font(.number(11.5, weight: .semibold)).foregroundStyle(.secondaryText)
      }
      Group {
        switch commitment {
        case .event(let event):
          Button("Done") { model.mark(event, .done) }.capsuleButton(prominent: true)
          Button("Skip") { model.mark(event, .skipped) }.capsuleButton()
        case .appointment(let task):
          Button("Done") { model.guideCompleted(task.id, source: .today) }.capsuleButton(prominent: true)
        }
      }
      .buttonBorderShape(.capsule).controlSize(.mini)
    }
    .font(.callout)
    .padding(.horizontal, 10).frame(minHeight: 34)
    .background(
      isNext ? Color.orange.opacity(0.12) : .clear,
      in: RoundedRectangle(cornerRadius: 10, style: .continuous)
    )
    .padding(isNext ? 3 : 0)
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
