import CheerPlanKit
import CoreLocation
import MapKit

/// The travel time by metro and train, from the timetables of Apple Maps. Apple gives an app only the time, not the lines and stops.
actor TransitTimes {
    static let shared = TransitTimes()

    /// Apple has timetables for about two weeks. For a later day it can give the time of a long walk, without an error.
    static let daysAhead = 13.0

    private struct Key: Hashable {
        let from: Coordinate, to: Coordinate, minute: Int, arrives: Bool
    }

    private var known: [Key: (seconds: Double, found: Date)] = [:]
    private var zones: [Coordinate: TimeZone] = [:]

    /// Looks up one trip of a plan. `time` is the time on the clock at the race, as all times in the app.
    /// With `arrives`, the supporter must be there at that time. If not, the supporter leaves at that time, and a wait for the metro is part of the result.
    func trip(from a: Coordinate, to b: Coordinate, at time: Date, arrives: Bool, in race: Race) async -> Spot.OwnTime? {
        let zone = await zone(of: race.course.points[0])
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var day = time.sameClock(in: zone, from: .current)
        guard day > .now.addingTimeInterval(-60) else { return nil }
        // For a race that is far away, the same day of an earlier week has about the same timetable.
        let weeks = Int((day.timeIntervalSinceNow / 86_400 - Self.daysAhead) / 7) + 1
        if day.timeIntervalSinceNow > Self.daysAhead * 86_400 { day = calendar.date(byAdding: .day, value: -7 * weeks, to: day) ?? day }
        guard let seconds = await seconds(from: a, to: b, at: day, arrives: arrives) else { return nil }
        // Children need more time on the stairs and on the platform.
        return .init(from: a, to: b, seconds: seconds + (race.rules.slow == true ? 300 : 0), checked: .now, at: time)
    }

    /// The trip that starts now.
    func now(from a: Coordinate, to b: Coordinate) async -> Double? { await seconds(from: a, to: b, at: .now, arrives: false) }

    private func seconds(from a: Coordinate, to b: Coordinate, at time: Date, arrives: Bool) async -> Double? {
        let key = Key(from: a, to: b, minute: Int(time.timeIntervalSince1970 / 60), arrives: arrives)
        if let old = known[key], old.found.timeIntervalSinceNow > -600 { return old.seconds }
        let r = MKDirections.Request()
        r.source = MKMapItem(placemark: .init(coordinate: .init(latitude: a.lat, longitude: a.lon)))
        r.destination = MKMapItem(placemark: .init(coordinate: .init(latitude: b.lat, longitude: b.lon)))
        r.transportType = .transit
        if arrives { r.arrivalDate = time } else { r.departureDate = time }
        guard let eta = try? await MKDirections(request: r).calculateETA(), eta.expectedTravelTime > 0 else { return nil }
        // The supporter also waits for the metro, or arrives early with it.
        let total = arrives ? time.timeIntervalSince(eta.expectedDepartureDate) : eta.expectedArrivalDate.timeIntervalSince(time)
        // An answer for another time says nothing about the wait.
        let seconds = total >= eta.expectedTravelTime && total < eta.expectedTravelTime + 2 * 3600 ? total : eta.expectedTravelTime
        if known.count > 200 { known = [:] }
        known[key] = (seconds, .now)
        return seconds
    }

    /// The time zone at the race. The supporter can still be at home, in another one.
    private func zone(of c: Coordinate) async -> TimeZone {
        if let z = zones[c] { return z }
        guard let z = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: c.lat, longitude: c.lon)).first?.timeZone else { return .current }
        zones[c] = z
        return z
    }
}
