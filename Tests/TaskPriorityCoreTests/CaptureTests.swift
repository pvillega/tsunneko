import Foundation
import Testing

@testable import TaskPriorityCore

@Suite struct CaptureTests {
  let f = Fixture()
  let bigMove: Project
  init() { bigMove = Project(name: "Big Move", areaID: f.home.id, share: 0) }
  var parser: CaptureParser {
    CaptureParser(
      calendar: Week.calendar, areas: [f.work, f.home, f.fun],
      projects: [f.alpha, f.beta, f.garden, bigMove])
  }

  // Now is Tuesday 8 Dec 2026, 10:00.
  let now = Week.at(1, 10)

  @Test func weekdayAndTimeMakeATimedItem() {
    let parse = parser.parse("Dentist thursday 9am @home", now: now)
    #expect(parse.title == "Dentist")
    #expect(parse.time == Week.at(3, 9))
    #expect(parse.areaID == f.home.id)
    #expect(parse.deferUntil == nil && parse.deadline == nil)
    #expect(parse.recognized == ["thursday", "9am", "@home"])
  }

  @Test func dateAloneDefersAndDueMakesADeadline() {
    #expect(parser.parse("Plan trip tomorrow", now: now).deferUntil == Week.at(2, 0))
    let due = parser.parse("File taxes due 2026-12-11", now: now)
    #expect(due.title == "File taxes")
    #expect(due.deadline == Week.at(5, 0).addingTimeInterval(-1))
    #expect(due.deferUntil == nil)
    // Same weekday means today; a bare time already past today means tomorrow.
    #expect(parser.parse("Call tue", now: now).deferUntil == Week.at(1, 0))
    #expect(parser.parse("Call at 9:30", now: now).time == Week.at(2, 9, 30))
    #expect(parser.parse("Call 21:15", now: now).time == Week.at(1, 21, 15))
    #expect(parser.parse("Call 12pm", now: now).time == Week.at(1, 12))
    #expect(parser.parse("Call 12am", now: now).time == Week.at(2, 0))
  }

  @Test func projectTagsMatchNamesAndSetTheArea() {
    let parse = parser.parse("Book van #big-move", now: now)
    #expect(parse.projectID == bigMove.id && parse.areaID == f.home.id)
    #expect(parse.title == "Book van")
    // A unique prefix matches; an unknown tag stays in the title.
    #expect(parser.parse("Weed #gard", now: now).projectID == f.garden.id)
    let unknown = parser.parse("Read #novels", now: now)
    #expect(unknown.title == "Read #novels" && unknown.unmatched == ["#novels"])
  }

  @Test func numbersThatAreNotTimesStayInTheTitle() {
    for text in ["Pay 12.50 to Ana", "Buy 3 lamps", "Read chapter 13", "Fix v2 bug at noon"] {
      let parse = parser.parse(text, now: now)
      #expect(parse.title == text && parse.time == nil, "\(text)")
    }
  }

  @Test func pastedListBecomesOneItemPerLine() {
    let items = parser.parseList("- Milk\n\n* Eggs tomorrow\n• Bread\n- [ ] Jam\n", now: now)
    #expect(items.map(\.title) == ["Milk", "Eggs", "Bread", "Jam"])
    #expect(items[1].deferUntil == Week.at(2, 0))
  }
}
