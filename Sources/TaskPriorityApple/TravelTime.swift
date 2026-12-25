#if canImport(EventKit)
  import EventKit
  import Foundation

  /// Travel time for an event (C3, Q6).
  enum TravelTime {
    /// The Travel Time set by hand in Calendar. It is not public API; this reads the private
    /// `travelTime` property only when the object answers to it, and never writes it (C19).
    static func calendarTravelMinutes(_ event: EKEvent) -> Int? {
      let selector = NSSelectorFromString("travelTime")
      guard event.responds(to: selector),
        let seconds = (event.value(forKey: "travelTime") as? NSNumber)?.doubleValue, seconds > 0,
        // A day at most: a huge value from an invite would trap in Int() or in the load sums.
        seconds.isFinite, seconds <= 86_400
      else { return nil }
      return Int((seconds / 60).rounded(.up))
    }
  }
#endif
