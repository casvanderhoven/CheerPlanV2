import Foundation

public enum TravelMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case walk, cycle, drive
    public var id: String { rawValue }

    /// Minutes to get ready and to park.
    public var fixedSeconds: Double {
        switch self {
        case .walk: 0
        case .cycle: 60
        case .drive: 300
        }
    }
}

public struct Runner: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    /// Planned time from start to finish, in seconds.
    public var finishSeconds: Double
    /// A later start wave, in seconds after the race start.
    public var startOffset: Double

    public init(id: UUID = UUID(), name: String, finishSeconds: Double, startOffset: Double = 0) {
        self.id = id
        self.name = name
        self.finishSeconds = finishSeconds
        self.startOffset = startOffset
    }
}

public struct Place: Codable, Hashable, Sendable {
    public var name: String
    public var coordinate: Coordinate

    public init(name: String, coordinate: Coordinate) {
        self.name = name
        self.coordinate = coordinate
    }
}

public struct Spot: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    /// Distance from the start of the course, in metres.
    public var metres: Double
    /// How the supporter travels to this spot.
    public var mode: TravelMode

    public init(id: UUID = UUID(), metres: Double, mode: TravelMode) {
        self.id = id
        self.metres = metres
        self.mode = mode
    }
}

/// A road that the supporter cannot use. It is a line on the map, so it stays valid after a new map download.
public struct Closure: Codable, Hashable, Sendable, Identifiable {
    public enum Scope: String, Codable, CaseIterable, Sendable { case everyone, cars }
    public var id: UUID
    public var name: String
    public var lines: [[Coordinate]]
    public var scope: Scope

    public init(id: UUID = UUID(), name: String, lines: [[Coordinate]], scope: Scope = .everyone) {
        self.id = id
        self.name = name
        self.lines = lines
        self.scope = scope
    }
}

/// How a route may use the course during the race.
public struct CourseRules: Codable, Hashable, Sendable {
    /// Cars never use or cross a closed course.
    public var closedForCars: Bool
    /// If this is false, a route on foot or by bicycle never crosses the course.
    public var canCross: Bool

    public init(closedForCars: Bool = true, canCross: Bool = true) {
        self.closedForCars = closedForCars
        self.canCross = canCross
    }
}

public struct Race: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var start: Date
    public var course: Course
    public var runners: [Runner]
    public var home: Place?
    public var spots: [Spot]
    public var closures: [Closure]
    public var rules: CourseRules
    public var session: RaceDaySession?

    public init(id: UUID = UUID(), name: String, start: Date, course: Course, runners: [Runner], home: Place? = nil,
                spots: [Spot] = [], closures: [Closure] = [], rules: CourseRules = CourseRules(), session: RaceDaySession? = nil) {
        self.id = id
        self.name = name
        self.start = start
        self.course = course
        self.runners = runners
        self.home = home
        self.spots = spots
        self.closures = closures
        self.rules = rules
        self.session = session
    }

    public var runnerNames: String {
        let n = runners.map(\.name)
        return n.count < 3 ? n.joined(separator: " and ") : n.dropLast().joined(separator: ", ") + " and " + n[n.count - 1]
    }

    public var actualStart: Date { session?.actualStart ?? start }

    /// The expected arrival of one runner. Sightings on race day correct it.
    public func arrival(of runner: Runner, at metres: Double) -> Date {
        let planned = { (m: Double) in runner.finishSeconds * m / max(1, course.length) }
        let begin = actualStart.addingTimeInterval(runner.startOffset)
        guard let seen = session?.sightings.last(where: { $0.metres > 0 }) else {
            return begin.addingTimeInterval(planned(metres))
        }
        let spent = seen.time.timeIntervalSince(begin), plan = planned(seen.metres)
        // An early sighting says little about the pace: a delay at 1 km is mostly a slow start.
        // The measured pace counts fully from halfway. One wrong tap must not change it too much.
        let weight = min(1, 2 * seen.metres / max(1, course.length))
        let factor = runners.count == 1 && plan > 0 ? 1 + (min(1.35, max(0.8, spent / plan)) - 1) * weight : 1
        let base = runners.count == 1 ? seen.time : begin.addingTimeInterval(planned(seen.metres))
        return base.addingTimeInterval((planned(metres) - planned(seen.metres)) * factor)
    }

    public func firstArrival(at metres: Double) -> Date { runners.map { arrival(of: $0, at: metres) }.min() ?? actualStart }
    public func lastArrival(at metres: Double) -> Date { runners.map { arrival(of: $0, at: metres) }.max() ?? actualStart }

    /// The time in which the runners should pass, with room for a small error in the pace.
    public func window(at metres: Double) -> ClosedRange<Date> {
        let first = firstArrival(at: metres), last = lastArrival(at: metres)
        let from = session?.sightings.last?.time ?? actualStart
        let early = max(120, first.timeIntervalSince(from) * 0.03), late = max(180, last.timeIntervalSince(from) * 0.05)
        return first.addingTimeInterval(-early)...last.addingTimeInterval(late)
    }
}
