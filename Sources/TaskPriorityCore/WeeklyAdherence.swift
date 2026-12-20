import Foundation

extension StatsInput {
  /// Each overlapping plan counts once. Only completions inside the requested window count,
  /// so a comparison through Wednesday never borrows Thursday's work.
  func weeklyAdherence(in range: ClosedRange<LocalDay>)
    -> (planned: Double, kept: Double, unplanned: Double)?
  {
    var planned = 0
    var kept = 0
    var unplanned = 0
    var hasPlan = false
    for (start, tasks) in weeklyPlans {
      let week = start...start.adding(days: 6)
      guard week.overlaps(range) else { continue }
      hasPlan = true
      planned += tasks.count
      var finished = Set<UUID>()
      for event in events(in: week.clamped(to: range)) where event.kind == .done {
        guard let task = event.taskID else { continue }
        if tasks.contains(task) { finished.insert(task) } else { unplanned += 1 }
      }
      kept += finished.count
    }
    return hasPlan ? (Double(planned), Double(kept), Double(unplanned)) : nil
  }
}
