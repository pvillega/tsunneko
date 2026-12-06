#if canImport(MapKit) && canImport(EventKit)
  import EventKit
  import Foundation
  import MapKit
  import TaskPriorityCore

  /// Estimates travel to upcoming events with a structured location, using Apple Maps (Q6).
  ///
  /// Calendar's own Travel Time wins when set (read in `TravelTime`). Estimates are cached per
  /// occurrence and refreshed at most every 15 minutes, for events starting within the next 6 hours.
  /// Without location permission or a route, the event simply has no travel time.
  public final class TravelEstimator: @unchecked Sendable {
    private var cache: [OccurrenceKey: (minutes: Int?, at: Date)] = [:]
    private let lock = NSLock()
    public var transport: MKDirectionsTransportType = .automobile

    public init() {}

    public func minutes(for key: OccurrenceKey) -> Int? {
      lock.withLock { cache[key]?.minutes }
    }

    /// Fills `travelMinutes` from the cache where Calendar has none.
    public func apply(to events: [CalendarEvent]) -> [CalendarEvent] {
      events.map { event in
        var event = event
        if event.travelMinutes == nil { event.travelMinutes = minutes(for: event.key) }
        return event
      }
    }

    /// Estimates travel for the events that need it. Returns true when any estimate changed.
    @discardableResult
    public func refresh(_ events: [EKEvent], now: Date = Date()) async -> Bool {
      var changed = false
      for event in events {
        guard !event.isAllDay, event.startDate > now,
          event.startDate.timeIntervalSince(now) < 6 * 3600,
          TravelTime.calendarTravelMinutes(event) == nil,
          let location = event.structuredLocation?.geoLocation
        else { continue }
        let key = OccurrenceKey(
          externalIdentifier: event.calendarItemExternalIdentifier ?? event.calendarItemIdentifier,
          occurrenceDate: event.occurrenceDate ?? event.startDate)
        if let cached = lock.withLock({ cache[key] }), now.timeIntervalSince(cached.at) < 900 {
          continue
        }
        let minutes = await estimate(to: location.coordinate, arrivingBy: event.startDate)
        lock.withLock {
          if cache[key]?.minutes != minutes { changed = true }
          cache[key] = (minutes, now)
        }
      }
      return changed
    }

    private func estimate(to coordinate: CLLocationCoordinate2D, arrivingBy date: Date) async
      -> Int?
    {
      let request = MKDirections.Request()
      request.source = MKMapItem.forCurrentLocation()
      if #available(macOS 26, *) {
        request.destination = MKMapItem(
          location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude),
          address: nil)
      } else {
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
      }
      request.transportType = transport
      request.arrivalDate = date
      guard let response = try? await MKDirections(request: request).calculateETA() else {
        return nil
      }
      return Int((response.expectedTravelTime / 60).rounded(.up))
    }
  }
#endif
