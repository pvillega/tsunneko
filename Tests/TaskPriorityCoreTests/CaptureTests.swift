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

  @Test func everydayShortDaysNeedDueOrOn() {
    // Now is Tuesday 8 Dec 2026: Sunday is the 13th, Saturday the 12th, Wednesday the 9th.
    let cream = parser.parse("Buy sun cream", now: now)
    #expect(cream.title == "Buy sun cream" && cream.deferUntil == nil && cream.recognized.isEmpty)
    #expect(parser.parse("Fix the sat nav", now: now).title == "Fix the sat nav")
    #expect(parser.parse("Wed anniversary gift", now: now).deferUntil == nil)
    let on = parser.parse("Buy sun cream on sat", now: now)
    #expect(on.title == "Buy sun cream" && on.deferUntil == Week.at(5, 0))
    #expect(on.recognized == ["on sat"])
    let due = parser.parse("Card due wed", now: now)
    #expect(due.title == "Card" && due.deadline == Week.at(3, 0).addingTimeInterval(-1))
    // Other short forms and full names still count on their own.
    #expect(parser.parse("Call fri", now: now).deferUntil == Week.at(4, 0))
    #expect(parser.parse("Call sunday", now: now).deferUntil == Week.at(6, 0))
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
    let at = parser.parse("Call at 9:30", now: now)
    #expect(at.title == "Call" && at.recognized == ["at 9:30"])
    #expect(parser.parse("Call 21:15", now: now).time == Week.at(1, 21, 15))
    // Now exactly counts as past; a time on a named day stays on that day even when past.
    #expect(parser.parse("Call 10:00", now: now).time == Week.at(2, 10))
    #expect(parser.parse("Call today 9am", now: now).time == Week.at(1, 9))
    let dueAt = parser.parse("File taxes due friday 5pm", now: now)
    #expect(dueAt.deadline == Week.at(4, 17) && dueAt.time == nil)
    #expect(parser.parse("Call 12pm", now: now).time == Week.at(1, 12))
    #expect(parser.parse("Call 12am", now: now).time == Week.at(2, 0))
  }

  @Test func projectTagsMatchNamesAndSetTheArea() {
    let parse = parser.parse("Book van #big-move", now: now)
    #expect(parse.projectID == bigMove.id && parse.areaID == f.home.id)
    #expect(parse.title == "Book van")
    #expect(parse.recognized == ["#big-move"])
    // A unique prefix matches; an unknown tag stays in the title.
    #expect(parser.parse("Weed #gard", now: now).projectID == f.garden.id)
    #expect(parser.parse("Weed #garden, then rest", now: now).projectID == f.garden.id)
    let unknown = parser.parse("Read #novels", now: now)
    #expect(unknown.title == "Read #novels" && unknown.unmatched == ["#novels"])
  }

  @Test func wordsMatchWhateverTheirCaseAndPunctuation() {
    let parse = parser.parse("Plan  trip Tomorrow,", now: now)
    #expect(parse.title == "Plan trip")
    #expect(parse.deferUntil == Week.at(2, 0))
    #expect(parser.parse("Call Ana At 9:30", now: now).time == Week.at(2, 9, 30))
    #expect(parser.parse("Call Ana 9PM.", now: now).time == Week.at(1, 21))
    let due = parser.parse("Pay rent due Friday", now: now)
    #expect(due.deadline == Week.at(5, 0).addingTimeInterval(-1) && due.deferUntil == nil)
    // So do the "on" and "due" that let a short everyday day count.
    let on = parser.parse("Buy sun cream On sat", now: now)
    #expect(on.title == "Buy sun cream" && on.deferUntil == Week.at(5, 0))
    let card = parser.parse("Card due: wed", now: now)
    #expect(card.title == "Card" && card.deadline == Week.at(3, 0).addingTimeInterval(-1))
    // A lone # or @ is not a tag, even when only one area could match.
    let hash = parser.parse("Ring # 5", now: now)
    #expect(hash.title == "Ring # 5" && hash.unmatched.isEmpty && hash.projectID == nil)
    let oneArea = CaptureParser(calendar: Week.calendar, areas: [f.home], projects: [])
    #expect(oneArea.parse("Meet @ cafe", now: now).areaID == nil)
  }

  @Test func numbersThatAreNotTimesStayInTheTitle() {
    // Only a whole weekday name or its first three letters is a day: "we" is not Wednesday.
    let notDays = parser.parse("Check what we need", now: now)
    #expect(notDays.title == "Check what we need" && notDays.deferUntil == nil)
    let outOfRange = ["Gate 24:00", "Bus 9:60", "Nap 13pm", "Room 0am", "Code 9:5", "Ratio 1:2:3"]
    for text in ["Pay 12.50 to Ana", "Buy 3 lamps", "Read chapter 13", "Fix v2 bug at noon"]
      + outOfRange
    {
      let parse = parser.parse(text, now: now)
      #expect(parse.title == text && parse.time == nil, "\(text)")
    }
  }

  /// Punctuation after the day does not stop `due` from making a deadline.
  @Test func dueReadsADayFollowedByPunctuation() {
    let parse = parser.parse("Report due friday, 5pm", now: now)
    #expect(parse.title == "Report")
    #expect(parse.deadline == Week.at(4, 17) && parse.time == nil)
  }

  /// A date the month does not have stays in the title instead of rolling into the next month.
  @Test func anImpossibleDateIsNotADate() {
    let parse = parser.parse("Pay rent 2027-02-30", now: now)
    #expect(parse.title == "Pay rent 2027-02-30")
    #expect(parse.deferUntil == nil && parse.deadline == nil)
  }

  /// A signed minute is no time, so it stays in the title instead of stopping the app.
  @Test func aSignedMinuteIsNotATime() {
    for text in ["Call 0:-1", "Call 12:-1am", "Call 5:-3"] {
      let parse = parser.parse(text, now: now)
      #expect(parse.title == text && parse.time == nil, "\(text)")
    }
  }

  @Test func digitsFromOtherScriptsAreNotATime() {
    // Arabic-Indic and full-width digits are numbers to Character but not to Int.
    for text in ["Call 9:٣٠", "Call 10:３０", "Call ９am"] {
      let parse = parser.parse(text, now: now)
      #expect(parse.title == text && parse.time == nil, "\(text)")
    }
  }

  /// On the day the clocks go forward, 9am is 9:00 by the clock.
  @Test func aTimeOnADaylightSavingDayIsItsClockTime() {
    let berlin = calendar(in: "Europe/Berlin")
    let friday = clock(berlin, 2027, 3, 26, 12)
    let parse = CaptureParser(calendar: berlin, areas: [], projects: [])
      .parse("Call mum sunday 9am", now: friday)
    #expect(parse.time == clock(berlin, 2027, 3, 28, 9))
  }

  @Test func pastedListBecomesOneItemPerLine() {
    let items = parser.parseList("- Milk\n\n* Eggs tomorrow\n• Bread\n- [ ] Jam\n", now: now)
    #expect(items.map(\.title) == ["Milk", "Eggs", "Bread", "Jam"])
    #expect(items[1].deferUntil == Week.at(2, 0))
    // Indented bullets, and a tab after the bullet, as some apps paste them.
    let indented = parser.parseList("  - Pears\n- \tPlums", now: now)
    #expect(indented.map(\.title) == ["Pears", "Plums"])
  }
}
