import Foundation
import TaskPriorityStore
import Testing

@Suite struct RecurrenceRuleTests {
  /// The rules a Mac spike rebuilt in EventKit with identical text. EventKit adds WKST itself.
  @Test(arguments: [
    "FREQ=WEEKLY;INTERVAL=1;BYDAY=MO,WE,FR",
    "FREQ=DAILY;INTERVAL=3;COUNT=10",
    "FREQ=MONTHLY;INTERVAL=1;BYDAY=2TU",
    "FREQ=MONTHLY;INTERVAL=1;BYMONTHDAY=1,15",
    "FREQ=MONTHLY;INTERVAL=1;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1",
    "FREQ=YEARLY;INTERVAL=1;UNTIL=20291231T230000Z;BYMONTH=3,9",
    "FREQ=WEEKLY;INTERVAL=2;BYDAY=SU;WKST=MO",
  ])
  func roundTripsEventKitRules(_ text: String) throws {
    let rule = try #require(RecurrenceRule(text))
    #expect(rule.text == text.replacingOccurrences(of: ";WKST=MO", with: ""))
    // Older snapshots kept the EKRecurrenceRule description.
    #expect(RecurrenceRule("EKRecurrenceRule <0x791ec34180> RRULE \(text)") == rule)
  }

  @Test func readsEachPart() {
    #expect(
      RecurrenceRule("FREQ=MONTHLY;BYDAY=2TU,-1FR")?.days
        == [.init(weekday: 3, week: 2), .init(weekday: 6, week: -1)])
    #expect(
      RecurrenceRule("RRULE:FREQ=DAILY;INTERVAL=3;COUNT=10")
        == RecurrenceRule(frequency: .daily, interval: 3, end: .count(10)))
    #expect(
      RecurrenceRule("FREQ=YEARLY;BYWEEKNO=20,-1;BYYEARDAY=1,-100;BYSETPOS=2")
        == RecurrenceRule(
          frequency: .yearly, weeksOfYear: [20, -1], yearDays: [1, -100], setPositions: [2]))
    // Lowercase, with a line break after it, as text pasted from a file can be.
    #expect(
      RecurrenceRule("freq=daily;interval=3\n") == RecurrenceRule(frequency: .daily, interval: 3))
  }

  @Test func readsUntilInUTCLocalTimeAndAsAWholeDay() {
    let madrid = TimeZone(identifier: "Europe/Madrid")!
    func until(_ text: String) -> RecurrenceRule.End? {
      RecurrenceRule("FREQ=DAILY;UNTIL=\(text)", timeZone: madrid)?.end
    }
    // 2029-12-31 23:00 UTC is midnight on 1 Jan 2030 in Madrid (UTC+1).
    let newYear = Date(timeIntervalSince1970: 1_893_452_400)
    #expect(until("20291231T230000Z") == .until(newYear))
    #expect(until("20300101T000000") == .until(newYear))
    #expect(until("20291231") == .until(newYear.addingTimeInterval(-1)))
  }

  @Test func rejectsWhatEventKitCannotBuild() {
    for text in [
      "FREQ=HOURLY", "FREQ=DAILY;BYHOUR=9", "FREQ=WEEKLY;BYDAY=XX", "FREQ=WEEKLY;BYDAY=0MO",
      "FREQ=DAILY;INTERVAL=0", "INTERVAL=2", "FREQ=YEARLY;BYMONTH=13", "FREQ=DAILY;UNTIL=2029",
      "FREQ=DAILY;UNTIL=20291341", "FREQ=MONTHLY;BYMONTHDAY=1,,15", "FREQ=WEEKLY;BYDAY=MO,,WE",
      "FREQ=DAILY;UNTIL=202912+3", "FREQ=DAILY;UNTIL=202912311", "FREQ=DAILY;UNTIL=20291231Z",
    ] {
      #expect(RecurrenceRule(text) == nil, "\(text)")
    }
  }
}
