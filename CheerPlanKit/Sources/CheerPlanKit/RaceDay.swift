import Foundation

/// The progress of the supporter on race day. Only the supporter changes it. A clock never records a sighting.
public struct RaceDaySession: Codable, Hashable, Sendable {
    public enum Phase: String, Codable, Sendable { case leave, travel, wait, missed, finished }

    public struct Result: Codable, Hashable, Sendable {
        public var spot: UUID
        public var metres: Double
        /// The first sighting. Nil when the supporter missed all runners.
        public var seenAt: Date?
        /// The time for each runner. Nil in a result of an older version, where `seenAt` counts for all runners.
        public var runners: [UUID: Date]?

        public func time(of runner: UUID) -> Date? { runners.map { $0[runner] } ?? seenAt }
    }

    public struct Sighting: Sendable {
        public let metres: Double
        public let time: Date
    }

    struct Snapshot: Codable, Hashable, Sendable {
        var phase: Phase
        var index: Int
        var results: [Result]
        // Optional, because a race day of an older version does not have these values.
        var seenHere: [UUID: Date]?
        var actualStart: Date?
        var reports: [Report]?
        var visited: Double?
    }

    /// A time from the race tracker app or from a friend. It is not a sighting.
    struct Report: Codable, Hashable, Sendable {
        var runner: UUID
        var metres: Double
        var time: Date
    }

    public var actualStart: Date
    private var reports: [Report]?
    /// The distance of the last spot where the supporter really was. Nil: they are still at the start place.
    private(set) var visited: Double?
    public private(set) var phase: Phase = .leave
    public private(set) var index = 0
    public private(set) var results: [Result] = []
    private var history: [Snapshot] = []
    /// The runners that the supporter already saw at the current spot, while they wait for another runner.
    public private(set) var seenHere: [UUID: Date]?
    /// The spot distance that belongs to `seenHere`.
    private var here: Double?
    /// The real place of the parked car. It can be different from the plan.
    public private(set) var car: Coordinate?

    public init(start: Date) { actualStart = start }

    public var sightings: [Sighting] { results.compactMap { r in r.seenAt.map { Sighting(metres: r.metres, time: $0) } } }
    public func sightings(of runner: UUID) -> [Sighting] {
        var out = results.compactMap { r in r.time(of: runner).map { Sighting(metres: r.metres, time: $0) } }
        if let time = seenHere?[runner], let here { out.append(Sighting(metres: here, time: time)) }
        return out
    }

    /// All known times of a runner, in the order of the course.
    public func times(of runner: UUID) -> [Sighting] {
        (sightings(of: runner) + (reports ?? []).filter { $0.runner == runner }.map { Sighting(metres: $0.metres, time: $0.time) }).sorted { $0.metres < $1.metres }
    }

    public mutating func report(_ runner: UUID, at metres: Double, time: Date) {
        remember()
        // A new time for the same place replaces the old one.
        reports = (reports ?? []).filter { $0.runner != runner || abs($0.metres - metres) > 50 } + [Report(runner: runner, metres: metres, time: time)]
    }

    public var canUndo: Bool { !history.isEmpty }

    private mutating func remember() {
        history.append(Snapshot(phase: phase, index: index, results: results, seenHere: seenHere, actualStart: actualStart, reports: reports, visited: visited))
        if history.count > 40 { history.removeFirst() }
    }

    private mutating func change(to phase: Phase, index: Int? = nil) {
        remember()
        self.phase = phase
        if let index { self.index = index }
    }

    public mutating func undo() {
        guard let last = history.popLast() else { return }
        phase = last.phase
        index = last.index
        results = last.results
        seenHere = last.seenHere
        reports = last.reports
        visited = last.visited
        if let start = last.actualStart { actualStart = start }
    }

    /// The race started at another time than planned.
    public mutating func started(at time: Date) {
        remember()
        actualStart = time
    }

    public mutating func depart() { if phase == .leave || phase == .missed { change(to: .travel) } }

    /// `car` is the place where the supporter parked, if this trip was by car.
    public mutating func arrive(at spot: Spot? = nil, car: Coordinate? = nil) {
        guard phase == .travel || phase == .leave else { return }
        change(to: .wait)
        visited = spot?.metres ?? visited
        if let car { self.car = car }
    }

    /// The supporter saw one runner. The next trip starts after the last runner.
    public mutating func saw(_ runner: UUID, of race: Race, at time: Date) {
        guard race.spots.indices.contains(index), phase == .wait || phase == .travel || phase == .leave, seenHere?[runner] == nil else { return }
        var seen = seenHere ?? [:]
        seen[runner] = time
        if race.runners.contains(where: { seen[$0.id] == nil }) {
            change(to: .wait)
            seenHere = seen
            here = race.spots[index].metres
        } else {
            next(race.spots, seen: seen, phase: .travel)
        }
    }

    /// The supporter saw all runners at the same time.
    public mutating func saw(_ spots: [Spot], at time: Date) {
        guard spots.indices.contains(index), phase != .finished else { return }
        next(spots, seen: nil, at: time, phase: .travel)
    }

    /// The supporter did not see each runner here, or decides to go to the next spot.
    public mutating func skip(_ spots: [Spot]) {
        guard spots.indices.contains(index), phase != .finished else { return }
        next(spots, seen: seenHere ?? [:], phase: seenHere == nil ? .missed : .travel)
    }

    /// The supporter goes directly to a later spot. The spots before it count as missed.
    public mutating func go(to target: Int, _ spots: [Spot]) {
        guard spots.indices.contains(target), target >= index, phase == .missed || phase == .leave || phase == .travel else { return }
        let from = index
        change(to: .travel, index: target)
        for s in spots[from..<target] { results.append(Result(spot: s.id, metres: s.metres, seenAt: nil, runners: [:])) }
    }

    private mutating func next(_ spots: [Spot], seen: [UUID: Date]?, at time: Date? = nil, phase: Phase) {
        let spot = spots[index], more = index + 1 < spots.count
        change(to: more ? phase : .finished, index: more ? index + 1 : index)
        results.append(Result(spot: spot.id, metres: spot.metres, seenAt: time ?? seen?.values.min(), runners: seen))
        seenHere = nil
        here = nil
    }
}

public struct RaceAlert: Hashable, Sendable, Identifiable {
    public let id: String
    public let date: Date
    public let title: String
    public let body: String
}

extension Race {
    public var currentSpot: Spot? {
        guard let session, session.phase != .finished, spots.indices.contains(session.index) else { return nil }
        return spots[session.index]
    }

    public func isOverdue(at now: Date) -> Bool {
        guard session?.phase == .wait, let spot = currentSpot else { return false }
        return now > window(at: spot.metres).upperBound
    }

    /// Alerts for the current trip and all later trips. They work without a network connection.
    /// A message some minutes before the first trip, for a supporter who did not start race day yet.
    public func reminder(_ legs: [LegCheck], time: (Date) -> String) -> RaceAlert? {
        guard home != nil, session == nil, let leg = legs.first, leg.leaveIsKnown else { return nil }
        return RaceAlert(id: "leave-0", date: leg.leaveBy.addingTimeInterval(-300), title: t("Leave in 5 minutes", "Vertrek over 5 minuten"),
                         body: t("\(runnerNames) should be at your first spot at \(time(leg.firstRunner)).", "\(runnerNames) komt rond \(time(leg.firstRunner)) langs je eerste plek."))
    }

    public func alerts(_ legs: [LegCheck], after now: Date, unit: DistanceUnit, time: (Date) -> String) -> [RaceAlert] {
        let from = session?.index ?? 0, phase = session?.phase ?? .leave
        if phase == .finished { return [] }
        var out: [RaceAlert] = []
        for (i, leg) in legs.enumerated() where i >= from {
            let place = Words.place(leg.spot.metres, of: course, unit: unit)
            if leg.leaveIsKnown, i > from || phase == .leave || phase == .missed {
                let minutes = Words.minutes(leg.travelSeconds)
                out.append(RaceAlert(id: "leave-\(i)", date: leg.leaveBy, title: t("Leave now for \(place)", "Vertrek nu naar \(place)"),
                                     body: t("\(minutes) min of travel. \(runnerNames) should be there at \(time(leg.firstRunner)).",
                                             "\(minutes) min reizen. \(runnerNames) komt daar rond \(time(leg.firstRunner)).")))
            }
            out.append(RaceAlert(id: "look-\(i)", date: leg.firstRunner.addingTimeInterval(-180), title: t("Look for \(runnerNames)", "Let op \(runnerNames)"),
                                 body: t("The expected time at \(place) is \(time(leg.firstRunner)).", "De verwachte tijd bij \(place) is \(time(leg.firstRunner)).")))
        }
        return out.filter { $0.date > now }.sorted { $0.date < $1.date }
    }
}
