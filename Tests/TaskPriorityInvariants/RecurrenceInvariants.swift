import Foundation
import PropertyBased
import TaskPriorityStore
import Testing

/// The parts of a repeat rule EventKit can build (requirements section 4, "Repeat rules"),
/// described from the raw parts rather than from the RRULE text under test.
struct RuleDraw: CustomStringConvertible {
  var frequency: RecurrenceRule.Frequency
  var interval: Int
  var days: [RecurrenceRule.Day]
  var monthDays: [Int]
  var months: [Int]
  var weeksOfYear: [Int]
  var yearDays: [Int]
  var setPositions: [Int]
  var end: RecurrenceRule.End?
  var timeZone: String

  var rule: RecurrenceRule {
    RecurrenceRule(
      frequency: frequency, interval: interval, days: days, monthDays: monthDays, months: months,
      weeksOfYear: weeksOfYear, yearDays: yearDays, setPositions: setPositions, end: end)
  }

  var description: String {
    "\(frequency) every \(interval), days \(days.map { "\($0.week)/\($0.weekday)" }), "
      + "month days \(monthDays), months \(months), weeks \(weeksOfYear), year days \(yearDays), "
      + "positions \(setPositions), end \(end.map { "\($0)" } ?? "none"), read in \(timeZone)"
  }
}

func nonZero(_ bound: Int) -> Generator<Int, Shrink.Integer<Int>> {
  Gen.int(in: -bound...bound).filter { $0 != 0 }
}

let ruleGen = zip(
  zip(
    oneOf([RecurrenceRule.Frequency.daily, .weekly, .monthly, .yearly]),
    Gen.int(in: 1...30),
    zip(Gen.int(in: 1...7), Gen<Int>.oneOf(Gen.always(0), nonZero(5)))
      .map { RecurrenceRule.Day(weekday: $0, week: $1) }.array(of: 0...3),
    nonZero(31).array(of: 0...3), Gen.int(in: 1...12).array(of: 0...2)),
  zip(
    nonZero(53).array(of: 0...2), nonZero(366).array(of: 0...2), nonZero(366).array(of: 0...2),
    Gen.int(in: 0...2), Gen.int(in: 1...40_000_000),
    oneOf(["UTC", "Europe/Madrid", "America/New_York", "Asia/Tokyo"]))
).map { first, second in
  let (frequency, interval, days, monthDays, months) = first
  let (weeks, yearDays, positions, endKind, endValue, zone) = second
  // UNTIL is written to the second in UTC, so whole minutes since 1970 round-trip exactly.
  let end: RecurrenceRule.End? =
    switch endKind {
    case 1: .count(endValue % 1000 + 1)
    case 2: .until(Date(timeIntervalSince1970: Double(endValue) * 60))
    default: nil
    }
  return RuleDraw(
    frequency: frequency, interval: interval, days: days, monthDays: monthDays, months: months,
    weeksOfYear: weeks, yearDays: yearDays, setPositions: positions, end: end,
    timeZone: zone)
}

@Suite struct RecurrenceInvariants {
  @Test("REC-1 · Repeat rules (section 4, 9aecd1b): every rule EventKit can build round-trips")
  func rulesRoundTripThroughSnapshotText() async {
    await propertyCheck(count: 1000, input: ruleGen) { draw in
      let rule = draw.rule
      // A UNTIL written in UTC reads the same whatever time zone the restore runs in.
      let zone = TimeZone(identifier: draw.timeZone)!
      #expect(RecurrenceRule(rule.text, timeZone: zone) == rule, "REC-1: \(rule.text) changed")
      // Older snapshots kept the EKRecurrenceRule description, and still restore.
      #expect(
        RecurrenceRule("EKRecurrenceRule <0x1> RRULE \(rule.text)", timeZone: zone) == rule,
        "REC-1: the description form of \(rule.text) changed")
    }
  }
}
