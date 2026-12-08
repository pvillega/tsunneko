import SwiftUI
import TaskPriorityCore
import TaskPriorityStore

/// Banners at the top of the menu for rituals that are due (C12). Skippable; they expire by themselves.
struct RitualBanners: View {
  let model: AppModel
  @Environment(\.openWindow) private var openWindow
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    TimelineView(.everyMinute) { timeline in
      VStack(spacing: 6) {
        ForEach(model.dueRituals(at: timeline.date)) { due in
          HStack(spacing: 10) {
            SymbolTile(systemName: icon(due.ritual.kind), color: .blue)
            Text("\(AppModel.ritualTitles[due.ritual.kind]!) is due").font(.callout)
            Spacer()
            Button("Start") {
              model.startRitual(due.ritual.kind)
              NSApplication.shared.activate()
              openWindow(id: "ritual")
              dismiss()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            Button("Skip") { model.finishRitual(due.ritual.kind, outcome: .skipped) }
              .controlSize(.small)
          }
          .buttonBorderShape(.capsule)
          .padding(10)
          .group()
        }
      }
    }
  }

  func icon(_ kind: Ritual.Kind) -> String {
    switch kind {
    case .dailyPlanning: "sunrise"
    case .shutdown: "moon"
    case .weeklyReview: "calendar.badge.checkmark"
    case .annualReview: "sparkles"
    }
  }
}

/// Final Version Perfected (C15): one question at a time, the answers become the plan order.
/// With `freeMinutes`, a budget bar shows the ordered tasks' likely time against it.
struct FVPChooser: View {
  let model: AppModel
  let items: [TaskRecord]
  var freeMinutes: Int? = nil
  let done: ([UUID]) -> Void
  @State private var session: FVPSession<UUID>?

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let question = session?.question {
        Text("Do you want to do this more than the marked one?").font(.headline)
        HStack(spacing: 10) {
          Image(systemName: "bookmark.fill").foregroundStyle(.orange)
          Text("Marked").foregroundStyle(.secondary)
          Text(title(question.benchmark)).fontWeight(.semibold).lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .group()
        VStack(alignment: .leading, spacing: 8) {
          Text(title(question.candidate)).font(.title3.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
          chips(question.candidate)
        }
        .card(tint: .green)
        HStack {
          Spacer()
          Button("No") { session?.answer(preferCandidate: false) }
            .buttonStyle(.bordered)
            .keyboardShortcut("n", modifiers: [])
          Button {
            session?.answer(preferCandidate: true)
          } label: {
            Label("Yes, more", systemImage: "checkmark")
          }
          .buttonStyle(.borderedProminent)
          .keyboardShortcut("y", modifiers: [])
        }
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        budget(ordered: session?.ordered ?? [])
      } else if let session {
        Text("Order").font(.headline)
        VStack(spacing: 0) {
          ForEach(Array(session.ordered.enumerated()), id: \.offset) { index, id in
            if index > 0 { Divider().padding(.leading, 36) }
            HStack(spacing: 10) {
              Text("\(index + 1)").font(.number(13)).foregroundStyle(Color.accentColor)
                .frame(width: 16)
              Text(title(id)).lineLimit(1)
              Spacer()
              if let likely = record(id)?.estimateLikely {
                Text(compactDuration(likely)).font(.number(11.5, weight: .semibold))
                  .foregroundStyle(.secondary)
              }
            }
            .padding(.horizontal, 10).frame(minHeight: 32)
          }
        }
        .group()
        budget(ordered: session.ordered)
        Button("Use this order") { done(session.ordered) }
          .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
      }
    }
    .onAppear { session = FVPSession(items: items.map(\.id)) }
  }

  @ViewBuilder func chips(_ id: UUID) -> some View {
    let record = record(id)
    HStack(spacing: 6) {
      if let project = model.projects.first(where: { $0.id == record?.projectId }) {
        let kind = model.areas.first { $0.id == project.project.areaID }?.area.kind ?? .personal
        Chip(text: project.name, systemImage: kind.symbol, tint: kind.tint)
      }
      if let min = record?.estimateMin, let max = record?.estimateMax {
        Chip(text: "\(min)–\(max) min", systemImage: "clock", tint: .secondary)
      }
    }
  }

  /// The ordered tasks so far as segments of a capsule, against the free time today.
  @ViewBuilder func budget(ordered: [UUID]) -> some View {
    let minutes = ordered.compactMap { record($0)?.estimateLikely }
    let total = minutes.reduce(0, +)
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline) {
        Text("Order · \(ordered.count) of \(items.count)")
          .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        Spacer()
        Text(compactDuration(total)).font(.number(15))
        if let freeMinutes {
          Text("of \(compactDuration(freeMinutes))").font(.number(12, weight: .semibold))
            .foregroundStyle(.secondary)
        }
      }
      if let freeMinutes, freeMinutes > 0 {
        GeometryReader { geo in
          HStack(spacing: 3) {
            ForEach(Array(minutes.enumerated()), id: \.offset) { index, value in
              Capsule().fill(total > freeMinutes ? Color.orange : .accentColor)
                .opacity(1 - Double(index % 2) * 0.25)
                .frame(
                  width: max(4, geo.size.width * Double(value) / Double(max(freeMinutes, total))))
            }
          }
        }
        .frame(height: 10)
        .padding(3)
        .background(.primary.opacity(0.06), in: Capsule())
      }
    }
    .padding(.top, 6)
  }

  func record(_ id: UUID) -> TaskRecord? { items.first { $0.id == id } }
  func title(_ id: UUID) -> String { record(id)?.title ?? "?" }
}

/// The window behind a ritual banner.
struct RitualWindow: View {
  @Bindable var model: AppModel
  @Environment(\.dismissWindow) private var dismissWindow

  var body: some View {
    Group {
      switch model.activeRitual {
      case .dailyPlanning: DailyPlanningView(model: model)
      case .shutdown: ShutdownView(model: model)
      case .weeklyReview: WeeklyReviewView(model: model)
      case .annualReview: AnnualReviewView(model: model)
      case nil:
        VStack(spacing: 12) {
          Text("Pick a ritual").font(.headline)
          HStack {
            ForEach(AppModel.ritualKinds, id: \.self) { kind in
              Button(AppModel.ritualTitles[kind]!) { model.activeRitual = kind }
            }
          }
        }
      }
    }
    .padding(20)
    .frame(minWidth: 520, minHeight: 480, alignment: .topLeading)
    // Finishing or skipping a ritual closes its window.
    .onChange(of: model.activeRitual) { old, new in
      if old != nil && new == nil { dismissWindow(id: "ritual") }
    }
  }
}

struct DailyPlanningView: View {
  let model: AppModel
  /// Set once the FVP order is saved, so the chooser does not start again.
  @State private var ordered = false

  var body: some View {
    let now = Date()
    let today = model.todayView(at: now)
    let missed = model.nowView(at: now)?.missed ?? []
    let planned = today?.groups.flatMap(\.tasks) ?? []
    let records = planned.compactMap { model.record($0.id) }
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        Label("Daily planning", systemImage: "sunrise.fill")
          .font(.title.weight(.bold)).symbolRenderingMode(.multicolor)
        if !missed.isEmpty {
          RitualSection("Missed yesterday or earlier") {
            ForEach(missed) { MissedRow(model: model, task: $0) }
          }
        }
        RitualSection("Today's calendar") {
          ForEach(Array((today?.commitments ?? []).enumerated()), id: \.offset) { _, item in
            CommitmentRow(model: model, commitment: item, now: now)
          }
          if today?.commitments.isEmpty ?? true {
            Text("Nothing fixed today.").foregroundStyle(.secondary)
          }
        }
        RitualSection("Order today's tasks") {
          ForEach(model.warnings(at: now, dailyPlanCount: planned.count), id: \.self) {
            Label(model.describe($0), systemImage: "exclamationmark.triangle").foregroundStyle(
              .orange)
          }
          if records.count < 2 || ordered {
            Text(
              records.isEmpty
                ? "No tasks are available today."
                : ordered ? "Saved. The Now view follows this order." : "Only one task today:"
            )
            .foregroundStyle(.secondary)
            if records.count == 1 { Text("• \(records[0].title)") }
          } else {
            Text(
              """
              These are the \(records.count) tasks available today. Compare them one at a time: \
              the first is marked, then for each next task say whether you want to do it more \
              than the marked one. Your answers become today's order.
              """
            )
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            ForEach(records, id: \.id) { Text("• \($0.title)").font(.callout) }
            Divider()
            FVPChooser(
              model: model, items: records,
              freeMinutes: model.timeline(at: now)?.freeMinutesLeft
            ) { order in
              model.applyPlan(order)
              ordered = true
            }
          }
        }
        HStack {
          Spacer()
          Button("Done") { model.finishRitual(.dailyPlanning, outcome: .done) }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
        }
      }
    }
  }
}

struct ShutdownView: View {
  let model: AppModel
  @State private var looseEnds = ""

  var body: some View {
    let now = Date()
    VStack(alignment: .leading, spacing: 14) {
      Label("Shutdown", systemImage: "moon.fill").font(.title.weight(.bold))
      RitualSection("Done today") {
        let done = model.doneToday(at: now)
        ForEach(done, id: \.id) { Text("✓ \($0.title)") }
        if done.isEmpty { Text("Nothing marked done today.").foregroundStyle(.secondary) }
      }
      RitualSection("Anything still on your mind? One per line goes to the inbox.") {
        TextEditor(text: $looseEnds).frame(height: 90).border(.quaternary)
      }
      RitualSection("Waiting for") {
        if model.waitingFor.isEmpty { Text("Nothing.").foregroundStyle(.secondary) }
        ForEach(model.waitingFor, id: \.id) { item in
          Text("\(item.title)\(item.waitingFor.map { " — \($0)" } ?? "")")
        }
      }
      Spacer()
      HStack {
        Spacer()
        Button("Shut down for today") {
          if !looseEnds.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            model.capture(looseEnds)
          }
          model.finishRitual(.shutdown, outcome: .done)
        }
        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
      }
    }
  }
}

struct RitualSection<Content: View>: View {
  let title: String
  @ViewBuilder let content: Content

  init(_ title: String, @ViewBuilder content: () -> Content) {
    self.title = title
    self.content = content()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
      VStack(alignment: .leading, spacing: 6) { content }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .group()
    }
  }
}
