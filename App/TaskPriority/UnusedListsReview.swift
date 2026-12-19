import SwiftUI
import TaskPriorityApple
import TaskPriorityStore

/// Settings › Lists: the 15-day check for the owner's lists with nothing open. Each flagged list
/// shows its completed reminders; it can be kept, or deleted only when it holds nothing at all,
/// after a confirmation. Completed reminders are never deleted.
struct UnusedListsReview: View {
  @Bindable var model: AppModel
  @State private var candidates: [UnusedLists.Candidate] = []
  @State private var expanded: String?
  @State private var confirmDelete: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Toggle("Check for unused lists every 15 days", isOn: $model.settings.checksUnusedLists)
        Spacer()
        Button("Check now") { Task { await model.checkUnusedLists(now: AppClock.now) } }
          .controlSize(.small)
      }
      if candidates.isEmpty {
        Text("No lists to review.").font(.callout).foregroundStyle(.secondary)
      } else {
        Text(
          "Lists to review: these have nothing left to do. Keep them, or delete a list that is completely empty."
        )
        .font(.callout).foregroundStyle(.secondary)
        // As tall as its rows, scrolling only when they don't fit.
        ViewThatFits(in: .vertical) {
          rows
          ScrollView { rows }.frame(maxHeight: 130)
        }
      }
    }
    .padding(10)
    .group()
    .task(id: model.revision) { candidates = await model.unusedListCandidates() }
    .confirmationDialog(
      "Delete the empty list \"\(confirmDelete.map(name) ?? "")\" from Reminders?",
      isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })
    ) {
      Button("Delete list", role: .destructive) {
        if let id = confirmDelete { Task { await model.deleteEmptyList(id) } }
      }
    } message: {
      Text("It has no reminders, open or completed. This cannot be undone.")
    }
  }

  var rows: some View {
    VStack(alignment: .leading, spacing: 6) {
      ForEach(candidates, id: \.listID) { row($0) }
    }
  }

  @ViewBuilder func row(_ candidate: UnusedLists.Candidate) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text(name(candidate.listID)).fontWeight(.medium)
        if candidate.isEmpty {
          Text("empty").font(.caption).foregroundStyle(.secondary)
        } else {
          Button("\(candidate.completed.count) completed") {
            expanded = expanded == candidate.listID ? nil : candidate.listID
          }
          .buttonStyle(.link).font(.caption)
        }
        Spacer()
        Button("Keep") { model.keepList(candidate.listID) }.controlSize(.small)
        if candidate.isEmpty {
          Button("Delete empty list…") { confirmDelete = candidate.listID }.controlSize(.small)
        }
      }
      if expanded == candidate.listID {
        ForEach(candidate.completed, id: \.id) { entry in
          Label(entry.title, systemImage: "checkmark.circle").font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.leading, 8)
      }
    }
  }

  func name(_ listID: String) -> String {
    let lists = model.bridge.reminderLists()
    return lists.displayNames[listID] ?? listID
  }
}
