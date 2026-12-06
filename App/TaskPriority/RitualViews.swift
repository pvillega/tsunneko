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
          HStack {
            Image(systemName: icon(due.ritual.kind)).foregroundStyle(.blue)
            Text("\(AppModel.ritualTitles[due.ritual.kind]!) is due").font(.callout)
            Spacer()
            Button("Start") {
              model.startRitual(due.ritual.kind)
              NSApplication.shared.activate()
              openWindow(id: "ritual")
              dismiss()
            }
            .controlSize(.small)
            Button("Skip") { model.finishRitual(due.ritual.kind, outcome: .skipped) }
              .controlSize(.small)
          }
          .padding(8)
          .background(.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }
      }
    }
  }

  func icon(_ kind: Ritual.Kind) -> String {
    switch kind {
    case .dailyPlanning: "sunrise"
    case .shutdown: "moon"
    case .weeklyReview: "calendar.badge.checkmark"
    }
  }
}

/// Final Version Perfected (C15): one question at a time, the answers become the plan order.
struct FVPChooser: View {
  let model: AppModel
  let items: [TaskRecord]
  let done: ([UUID]) -> Void
  @State private var session: FVPSession<UUID>?

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let question = session?.question {
        Text("Do you want to do this more than the marked one?").font(.headline)
        Text("Marked: \(title(question.benchmark))").foregroundStyle(.secondary)
        Text(title(question.candidate)).font(.title3.weight(.semibold))
        HStack {
          Button("Yes, more") { session?.answer(preferCandidate: true) }
            .keyboardShortcut("y", modifiers: [])
          Button("No") { session?.answer(preferCandidate: false) }
            .keyboardShortcut("n", modifiers: [])
        }
        Text("\(session?.ordered.count ?? 0) of \(items.count) ordered").font(.caption)
          .foregroundStyle(.secondary)
      } else if let session {
        Text("Order").font(.headline)
        ForEach(Array(session.ordered.enumerated()), id: \.offset) { index, id in
          Text("\(index + 1). \(title(id))")
        }
        Button("Use this order") { done(session.ordered) }.buttonStyle(.borderedProminent)
      }
    }
    .onAppear { session = FVPSession(items: items.map(\.id)) }
  }

  func title(_ id: UUID) -> String { items.first { $0.id == id }?.title ?? "?" }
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
      case nil:
        VStack(spacing: 12) {
          Text("Pick a ritual").font(.headline)
          HStack {
            Button("Daily planning") { model.activeRitual = .dailyPlanning }
            Button("Shutdown") { model.activeRitual = .shutdown }
            Button("Weekly Review") { model.activeRitual = .weeklyReview }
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
  @State private var ordering = false

  var body: some View {
    let now = Date()
    let today = model.todayView(at: now)
    let missed = model.nowView(at: now)?.missed ?? []
    let planned = today?.groups.flatMap(\.tasks) ?? []
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        Text("Daily planning").font(.title2.weight(.semibold))
        if !missed.isEmpty {
          RitualSection("Missed yesterday or earlier") {
            ForEach(missed) { task in
              HStack {
                Text(task.title)
                Spacer()
                Button("Done") { model.complete(task.id) }
                Button("Drop") { model.setStatus(task.id, .dropped) }
              }
            }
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
        RitualSection("Candidates for today") {
          ForEach(planned) { task in Text("• \(task.title)") }
          ForEach(model.warnings(at: now, dailyPlanCount: planned.count), id: \.self) {
            Label(model.describe($0), systemImage: "exclamationmark.triangle").foregroundStyle(
              .orange)
          }
        }
        if ordering {
          FVPChooser(model: model, items: planned.compactMap { model.record($0.id) }) { order in
            model.applyPlan(order)
            ordering = false
          }
        } else {
          HStack {
            Button("Order with FVP (optional)") { ordering = true }.disabled(planned.count < 2)
            Spacer()
            Button("Done") { model.finishRitual(.dailyPlanning, outcome: .done) }
              .buttonStyle(.borderedProminent)
          }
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
      Text("Shutdown").font(.title2.weight(.semibold))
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
        .buttonStyle(.borderedProminent)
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
    VStack(alignment: .leading, spacing: 4) {
      Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
      content
    }
  }
}
