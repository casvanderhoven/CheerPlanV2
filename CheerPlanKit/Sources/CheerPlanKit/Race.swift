import Foundation

public enum TravelMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case walk, cycle, drive, transit
    public var id: String { rawValue }

    /// The modes for which the street map gives a route. A metro or a train follows a timetable that the app does not have.
    public static let onStreets: [TravelMode] = [.walk, .cycle, .drive]

    /// Minutes to get ready and to park.
    public var fixedSeconds: Double {
        switch self {
        case .walk, .transit: 0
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
    /// True when the supporter does not know the finish time, so that the finish time is a guess. Nil: the time is known.
    public var isGuess: Bool?
    /// Expected times at some distances, for a runner who does not run at an even pace. Nil: even pace.
    public var splits: [Split]?

    public struct Split: Codable, Hashable, Sendable {
        public var metres: Double
        /// Seconds after the start of this runner.
        public var seconds: Double

        public init(metres: Double, seconds: Double) {
            self.metres = metres
            self.seconds = seconds
        }
    }

    /// The splits that can be true: each one is later than the one before, and before the finish.
    private func usable(_ length: Double) -> [Split] {
        var out: [Split] = []
        for s in (splits ?? []).sorted(by: { $0.metres < $1.metres }) {
            let isFurther = s.metres > (out.last?.metres ?? 0) && s.metres < length
            let isLater = s.seconds > (out.last?.seconds ?? 0) && s.seconds < finishSeconds
            if isFurther && isLater { out.append(s) }
        }
        return out
    }

    /// The planned time at a distance, in seconds after the start of this runner.
    public func planned(at metres: Double, length: Double) -> Double {
        let length = max(1, length)
        var a = Split(metres: 0, seconds: 0), b = Split(metres: length, seconds: finishSeconds)
        for s in usable(length) {
            if s.metres <= metres { a = s } else {
                b = s
                break
            }
        }
        return a.seconds + (b.seconds - a.seconds) * (metres - a.metres) / max(1, b.metres - a.metres)
    }

    public init(id: UUID = UUID(), name: String, finishSeconds: Double, startOffset: Double = 0, isGuess: Bool? = nil) {
        self.id = id
        self.name = name
        self.finishSeconds = finishSeconds
        self.startOffset = startOffset
        self.isGuess = isGuess
    }

    /// A finish time for a supporter who does not know it.
    public enum Level: String, CaseIterable, Sendable, Identifiable {
        case fast, average, easy
        public var id: String { rawValue }

        /// The time for a half marathon. A longer race has a slower pace.
        private var half: Double { self == .fast ? 6000 : self == .average ? 7500 : 9300 }

        public func seconds(for length: Double) -> Double { max(300, (half * pow(max(500, length) / 21_097.5, 1.06) / 300).rounded() * 300) }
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
    /// The travel time from Apple Maps or from the supporter, for a trip by metro or train.
    public var own: OwnTime?

    /// The time belongs to one trip. After a change of the spot or of the place before it, the app does not use it.
    public struct OwnTime: Codable, Hashable, Sendable {
        public var from: Coordinate, to: Coordinate, seconds: Double
        /// When Apple Maps gave this time. Nil: the supporter typed it, so the app never replaces it.
        public var checked: Date?
        /// The time in the plan for which Apple Maps gave the travel time.
        public var at: Date?

        public init(from: Coordinate, to: Coordinate, seconds: Double, checked: Date? = nil, at: Date? = nil) {
            self.from = from
            self.to = to
            self.seconds = seconds
            self.checked = checked
            self.at = at
        }

        public func fits(_ a: Coordinate, _ b: Coordinate) -> Bool { from.distance(to: a) < 150 && to.distance(to: b) < 150 }
    }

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
    /// The travel modes that cannot use the road. Nil: `scope` decides.
    public var modes: [TravelMode]?
    /// Only for a closure from a road authority.
    public var official: Official?

    public enum Reason: String, Codable, Sendable { case roadworks, event, accident, other }

    public struct Official: Codable, Hashable, Sendable {
        /// The number of the closure at the road authority.
        public var id: String
        /// For example "Gemeente Breda".
        public var authority: String
        public var reason: Reason
        public var from: Date
        /// Nil when the end is not known.
        public var until: Date?
        /// If this is false, the road is closed only in the direction of the line.
        public var bothWays: Bool
        /// The supporter says that this road is open.
        public var reopened: Bool?
    }

    public var isOpen: Bool { official?.reopened == true }

    public func closes(_ mode: TravelMode) -> Bool { !isOpen && mode != .transit && (modes?.contains(mode) ?? (scope == .everyone || mode == .drive)) }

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
    /// The supporter needs more time on foot and by bicycle, for example with children.
    public var slow: Bool?

    /// The part of the normal speed.
    var pace: Double { slow == true ? 0.75 : 1 }

    public init(closedForCars: Bool = true, canCross: Bool = true, slow: Bool? = nil) {
        self.closedForCars = closedForCars
        self.canCross = canCross
        self.slow = slow
    }
}

/// How the supporter wants to spend the day.
public struct Travel: Codable, Hashable, Sendable {
    public enum Busy: String, Codable, CaseIterable, Sendable, Identifiable {
        case calm, normal, most
        public var id: String { rawValue }
    }

    /// All modes that the supporter can use.
    public var modes: [TravelMode]
    public var busy: Busy

    public init(modes: [TravelMode], busy: Busy = .normal) {
        self.modes = modes
        self.busy = busy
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
    /// The last time that the app read the official closures for this race.
    public var closuresChecked: Date?
    /// A plan with estimated travel times. A better plan replaces it when the streets arrive.
    public var draft: Draft?
    /// Nil for a race from an older version of the app, and for a race from a friend.
    public var travel: Travel?
    /// The time zone of the iPhone when `start` got its value. See `inZone`.
    public var zone: String?
    /// The supporter wants a message when it is time to leave for the first spot.
    public var reminder: Bool?
    /// The ID in the race list. Nil when the supporter added the course.
    public var listed: String?
    /// About the closures from the race list.
    public var listCheck: ClosureCheck?

    public struct Draft: Codable, Hashable, Sendable {
        public var mode: TravelMode
        public var spots: [Spot]

        public init(mode: TravelMode, spots: [Spot]) {
            self.mode = mode
            self.spots = spots
        }
    }

    /// The travel mode for a better plan. Nil when the supporter already changed the estimated plan.
    public var draftMode: TravelMode? { draft.flatMap { $0.spots == spots && session == nil ? $0.mode : nil } }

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

    public var busy: Travel.Busy { travel?.busy ?? .normal }

    /// The start is a time on the clock at the race. A supporter who types 10:00 at home, and then flies to another
    /// time zone, still means 10:00 there.
    public func inZone(_ now: TimeZone) -> Race {
        var r = self
        r.zone = now.identifier
        guard session == nil, let zone, zone != now.identifier, let old = TimeZone(identifier: zone) else { return r }
        r.start = start.sameClock(in: now, from: old)
        return r
    }

    public var runnerNames: String { Self.names(runners) }

    public static func names(_ runners: [Runner]) -> String {
        let n = runners.map(\.name)
        let and = t(" and ", " en ")
        return n.count < 3 ? n.joined(separator: and) : n.dropLast().joined(separator: ", ") + and + n[n.count - 1]
    }

    public var actualStart: Date { session?.actualStart ?? start }

    /// The expected arrival of one runner. Sightings on race day correct it.
    public func arrival(of runner: Runner, at metres: Double) -> Date {
        let length = course.length, planned = { (m: Double) in runner.planned(at: m, length: length) }
        let begin = actualStart.addingTimeInterval(runner.startOffset)
        guard let seen = session?.times(of: runner.id).last(where: { $0.metres > 0 }) else {
            return begin.addingTimeInterval(planned(metres))
        }
        let spent = seen.time.timeIntervalSince(begin), plan = planned(seen.metres)
        // An early sighting says little about the pace: a delay at 1 km is mostly a slow start.
        // The measured pace counts fully from halfway. One wrong tap must not change it too much.
        let weight = min(1, 2 * seen.metres / max(1, course.length))
        let factor = plan > 0 ? 1 + (min(1.35, max(0.8, spent / plan)) - 1) * weight : 1
        return seen.time.addingTimeInterval((planned(metres) - planned(seen.metres)) * factor)
    }

    /// The place where a runner should be now. Nil before the start and after the finish.
    public func position(of runner: Runner, at time: Date) -> Double? {
        guard time > actualStart.addingTimeInterval(runner.startOffset), time < arrival(of: runner, at: course.length) else { return nil }
        // After a time further on the course, the runner cannot be before that place.
        var low = session?.times(of: runner.id).last(where: { $0.time <= time })?.metres ?? 0, high = course.length
        for _ in 0..<24 {
            let mid = (low + high) / 2
            if arrival(of: runner, at: mid) <= time { low = mid } else { high = mid }
        }
        return low
    }

    /// False when a runner cannot be at this place at this time, so that a typing error does not break the plan.
    public func accepts(_ time: Date, at metres: Double, for runner: Runner, now: Date) -> Bool {
        guard time <= now.addingTimeInterval(60), metres > 0, metres <= course.length + 1 else { return false }
        let begin = RaceDaySession.Sighting(metres: 0, time: actualStart.addingTimeInterval(runner.startOffset))
        let known = [begin] + (session?.times(of: runner.id).filter { abs($0.metres - metres) > 50 } ?? [])
        let before = known.last { $0.metres < metres }, after = known.first { $0.metres > metres }
        // Seven metres each second is faster than the world record on 1 km.
        if let before, time.timeIntervalSince(before.time) < (metres - before.metres) / 7 { return false }
        if let after, after.time.timeIntervalSince(time) < (after.metres - metres) / 7 { return false }
        return true
    }

    public func firstArrival(at metres: Double) -> Date { runners.map { arrival(of: $0, at: metres) }.min() ?? actualStart }
    public func lastArrival(at metres: Double) -> Date { runners.map { arrival(of: $0, at: metres) }.max() ?? actualStart }

    /// The runners that the supporter did not see yet at the current spot.
    public var expected: [Runner] {
        let seen = session?.seenHere ?? [:]
        return runners.filter { seen[$0.id] == nil }
    }

    /// The time in which the expected runners should pass, with room for a small error in the pace.
    public func window(at metres: Double) -> ClosedRange<Date> {
        let all = expected.isEmpty ? runners : expected, times = all.map { arrival(of: $0, at: metres) }
        let first = times.min() ?? actualStart, last = times.max() ?? actualStart
        let from = session?.sightings.last?.time ?? actualStart
        // A guess can be far from the real time. After a sighting, the pace is known.
        let isGuess = session?.sightings.isEmpty != false && (expected.isEmpty ? runners : expected).contains { $0.isGuess == true }
        let early = max(120, first.timeIntervalSince(from) * (isGuess ? 0.12 : 0.03)), late = max(180, last.timeIntervalSince(from) * (isGuess ? 0.15 : 0.05))
        return first.addingTimeInterval(-early)...last.addingTimeInterval(late)
    }
}

extension Race {
    /// The official closures, with the closest one to the course first. The road authorities have one record
    /// for each part of a street. Such parts are together here.
    public var officialClosures: [[Closure]] {
        struct Street: Hashable {
            let name: String, authority: String, reason: Closure.Reason, until: Date?, modes: [TravelMode]?, bothWays: Bool
        }
        let near = closures.filter { $0.official != nil && $0.lines.first?.isEmpty == false }
            .map { c in (c, course.nearest(to: c.lines[0][c.lines[0].count / 2]).offset) }.sorted { $0.1 < $1.1 }.map(\.0)
        var out: [[Closure]] = [], place: [Street: Int] = [:]
        for c in near {
            guard let o = c.official, !c.name.isEmpty else {
                out.append([c])
                continue
            }
            let street = Street(name: c.name, authority: o.authority, reason: o.reason, until: o.until, modes: c.modes, bothWays: o.bothWays)
            if let i = place[street] { out[i].append(c) } else {
                place[street] = out.count
                out.append([c])
            }
        }
        return out
    }

    /// The number of closed streets, as the list shows them.
    public var closedCount: Int {
        closures.filter { $0.official == nil }.count + officialClosures.filter { $0.contains { !$0.isOpen } }.count
    }
}

extension Date {
    /// The moment at which a clock in another time zone shows the same day and time.
    public func sameClock(in zone: TimeZone, from old: TimeZone) -> Date {
        // The time at the race can have another offset than the time of this moment, because of summer time.
        var a = Calendar(identifier: .gregorian), b = a
        a.timeZone = old
        b.timeZone = zone
        return b.date(from: a.dateComponents([.year, .month, .day, .hour, .minute, .second], from: self)) ?? self
    }
}
