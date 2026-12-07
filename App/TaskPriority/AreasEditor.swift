import SwiftUI
import TaskPriorityCore
import TaskPriorityStore

/// The areas section, the same in onboarding and in Settings: one row per area, clicked to edit its
/// name, kind and planned hours; any area but the last work area can be removed. Put it in a Form.
struct AreasEditor: View {
  let model: AppModel
  @State private var editingArea: UUID?

  /// In the order they were created, so a row doesn't jump while its name is edited.
  var orderedAreas: [AreaRecord] { model.areas.sorted { $0.createdAt < $1.createdAt } }

  var body: some View {
    Section("Areas, with planned hours per week") {
      ForEach(orderedAreas, id: \.id) { area in
        if editingArea == area.id {
          AreaEditor(model: model, area: area) { editingArea = nil }
        } else {
          HStack {
            VStack(alignment: .leading, spacing: 2) {
              Text(area.name.isEmpty ? "Untitled area" : area.name)
              Text("\(area.kind.label) · \(area.weeklyHours.formatted()) h per week")
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Edit") { editingArea = area.id }.buttonStyle(.borderless)
            if model.canRemove(area) {
              Button(role: .destructive) {
                model.removeArea(area)
              } label: {
                Image(systemName: "minus.circle")
              }
              .buttonStyle(.borderless)
              .help("Remove this area")
            }
          }
          .padding(.vertical, 4)
          .contentShape(Rectangle())
          .onTapGesture { editingArea = area.id }
        }
      }
      Button {
        let area = AreaRecord(
          Area(name: "New area", kind: .personal, weeklyHours: 5), at: Date())
        model.saveArea(area)
        editingArea = area.id
      } label: {
        Label("Add area", systemImage: "plus")
      }
    }
  }
}

/// Inline editor for one area: name, kind and planned hours, saved as they change.
struct AreaEditor: View {
  let model: AppModel
  let area: AreaRecord
  let done: () -> Void

  func save(_ change: (inout AreaRecord) -> Void) {
    var copy = area
    change(&copy)
    model.saveArea(copy)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("Name")
        TextField(
          "Name", text: Binding(get: { area.name }, set: { name in save { $0.name = name } })
        )
        .textFieldStyle(.roundedBorder)
        .labelsHidden()
      }
      // Labels are plain text and controls hide theirs, so a grouped Form (Settings) lays this out
      // the same as onboarding instead of turning each picker into its own labelled row.
      HStack(spacing: 8) {
        Text("Kind")
        Picker(
          "Kind", selection: Binding(get: { area.kind }, set: { kind in save { $0.kind = kind } })
        ) {
          ForEach([Area.Kind.work, .personal, .freeTime], id: \.self) { Text($0.label).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
        // Work must keep at least one area.
        .disabled(model.isLastWorkArea(area))
        Text("Hours per week").padding(.leading, 16)
        TextField(
          "Hours",
          value: Binding(get: { area.weeklyHours }, set: { h in save { $0.weeklyHours = h } }),
          format: .number
        )
        .textFieldStyle(.roundedBorder)
        .labelsHidden()
        .frame(width: 56)
        .multilineTextAlignment(.trailing)
        Stepper(
          "", value: Binding(get: { area.weeklyHours }, set: { h in save { $0.weeklyHours = h } }),
          in: 0...100
        )
        .labelsHidden()
      }
      Button("Done", action: done).keyboardShortcut(.defaultAction)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
    .padding(8)
    .background(.blue.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
  }
}

extension Area.Kind {
  var label: String {
    switch self {
    case .work: "Work"
    case .personal: "Personal"
    case .freeTime: "Free time"
    }
  }
}
