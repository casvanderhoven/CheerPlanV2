import Foundation

/// Decides when the supporter has left the route, so that the app looks for a new one.
/// In a park or on a square, the closest known street can be far away. A new route does not help there.
public struct RouteWatcher: Sendable {
    /// The distance to the route that is still normal, in metres.
    static let normal = 45.0

    private var allowed = RouteWatcher.normal
    private var since: Date?
    private var last: (place: Coordinate, time: Date)?

    public init() {}

    /// Call this for each new route, with the distance between the supporter and the route.
    public mutating func started(at place: Coordinate?, offset: Double, time: Date) {
        allowed = max(Self.normal, offset + 25)
        since = nil
        last = place.map { ($0, time) }
    }

    /// Call this for each new position only. An old position says nothing about the route.
    public mutating func needsRoute(at place: Coordinate, offset: Double, accuracy: Double, time: Date) -> Bool {
        if offset < Self.normal { allowed = Self.normal }
        guard offset > max(allowed, accuracy) else {
            since = nil
            return false
        }
        let start = since ?? time
        since = start
        guard time.timeIntervalSince(start) >= 5 else { return false }
        if let last, time.timeIntervalSince(last.time) < 20 || last.place.distance(to: place) < 40 { return false }
        return true
    }
}
