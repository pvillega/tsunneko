import SwiftUI
import TaskPriorityStore

struct GoalCheckInStrips: View {
  let strips: [GoalCheckInStrip]

  var body: some View {
    GroupHeader(title: "Goal check-ins", systemImage: "flag").padding(.top, 8)
    VStack(alignment: .leading, spacing: 10) {
      ForEach(strips) { strip in
        if strip.id != strips.first?.id { Divider() }
        Text(strip.name).font(.headline)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), alignment: .leading)], spacing: 10) {
          ForEach(strip.marks.indices, id: \.self) { index in
            let mark = strip.marks[index]
            VStack(alignment: .leading, spacing: 4) {
              Text(mark.day.start(in: .current), format: .dateTime.month().day())
                .font(.caption).foregroundStyle(.secondaryText)
              CheckInChip(rating: mark.rating)
            }
            .accessibilityElement(children: .combine)
          }
        }
      }
    }
    .padding(14).group()
  }
}
