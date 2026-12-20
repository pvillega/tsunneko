import SwiftUI
import TaskPriorityCore

/// Quick capture (flow 1, R3-Q4): type, see what was understood, press Return.
/// Pasting several lines adds one inbox item per line.
struct CaptureField: View {
  let model: AppModel
  @State private var text = ""
  @FocusState private var focused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .center, spacing: 8) {
        TextField("Capture a thought…", text: $text, axis: .vertical)
          .textFieldStyle(.plain)
          .accessibilityLabel("Capture")
          .lineLimit(1...6)
          .focused($focused)
          .onSubmit(add)
          .padding(.horizontal, 12).padding(.vertical, 9)
          .background(Meridian.wash, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Meridian.line))
        Button("Add", action: add)
          .capsuleButton()
          .controlSize(.large)
          .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
      if !previews.isEmpty {
        VStack(alignment: .leading, spacing: 2) {
          ForEach(Array(previews.enumerated()), id: \.offset) { _, parse in
            Text(describe(parse)).font(.caption).foregroundStyle(.secondaryText).lineLimit(1)
              .padding(.leading, 12)
          }
        }
      }
    }
    .onAppear { focused = true }
  }

  var previews: [CaptureParse] {
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
    let parser = CaptureParser(
      calendar: .current, areas: model.areas.map(\.area), projects: model.projects.map(\.project))
    return parser.parseList(text, now: AppClock.now)
  }

  func describe(_ parse: CaptureParse) -> String {
    var parts = ["“\(parse.title)”"]
    if let id = parse.projectID, let name = model.projects.first(where: { $0.id == id })?.name {
      parts.append("project \(name)")
    } else if let id = parse.areaID, let name = model.areas.first(where: { $0.id == id })?.name {
      parts.append("area \(name)")
    }
    if let time = parse.time {
      parts.append("at \(time.formatted(date: .abbreviated, time: .shortened))")
    }
    if let day = parse.deferUntil {
      parts.append("from \(day.formatted(date: .abbreviated, time: .omitted))")
    }
    if let due = parse.deadline {
      parts.append("due \(due.formatted(date: .abbreviated, time: .omitted))")
    }
    return "→ " + parts.joined(separator: ", ")
  }

  func add() {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    model.capture(trimmed)
    text = ""
  }
}
