import Foundation

/// The progress of the supporter on race day. Only the supporter changes it. A clock never records a sighting.
public struct RaceDaySession: Codable, Hashable, Sendable {
    public enum Phase: String, Codable, Sendable { case leave, travel, wait, missed, finished }

    public struct Result: Codable, Hashable, Sendable {
        public var spot: UUID
        public var metres: Double
        /// Nil when the supporter missed the runner.
        public var seenAt: Date?
    }

    public struct Sighting: Sendable {
        public let metres: Double
        public let time: Date
    }

    struct Snapshot: Codable, Hashable, Sendable {
        var phase: Phase
        var index: Int
        var results: [Result]
    }

    public var actualStart: Date
    public private(set) var phase: Phase = .leave
    public private(set) var index = 0
    public private(set) var results: [Result] = []
    private var history: [Snapshot] = []

    public init(start: Date) { actualStart = start }

    public var sightings: [Sighting] { results.compactMap { r in r.seenAt.map { Sighting(metres: r.metres, time: $0) } } }
    public var canUndo: Bool { !history.isEmpty }

    private mutating func change(to phase: Phase, index: Int? = nil) {
        history.append(Snapshot(phase: self.phase, index: self.index, results: results))
        if history.count > 40 { history.removeFirst() }
        self.phase = phase
        if let index { self.index = index }
    }

    public mutating func undo() {
        guard let last = history.popLast() else { return }
        phase = last.phase
        index = last.index
        results = last.results
    }

    public mutating func depart() { if phase == .leave || phase == .missed { change(to: .travel) } }
    public mutating func arrive() { if phase == .travel || phase == .leave { change(to: .wait) } }

    public mutating func saw(_ spots: [Spot], at time: Date) {
        guard spots.indices.contains(index), phase != .finished else { return }
        let spot = spots[index], more = index + 1 < spots.count
        change(to: more ? .travel : .finished, index: more ? index + 1 : index)
        results.append(Result(spot: spot.id, metres: spot.metres, seenAt: time))
    }

    /// The supporter did not see the runner here, or decides to go to the next spot.
    public mutating func skip(_ spots: [Spot]) {
        guard spots.indices.contains(index), phase != .finished else { return }
        let spot = spots[index], more = index + 1 < spots.count
        change(to: more ? .missed : .finished, index: more ? index + 1 : index)
        results.append(Result(spot: spot.id, metres: spot.metres, seenAt: nil))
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
    public func alerts(_ legs: [LegCheck], after now: Date, unit: DistanceUnit, time: (Date) -> String) -> [RaceAlert] {
        let from = session?.index ?? 0, phase = session?.phase ?? .leave
        if phase == .finished { return [] }
        var out: [RaceAlert] = []
        for (i, leg) in legs.enumerated() where i >= from {
            let place = Words.place(leg.spot.metres, of: course, unit: unit)
            if i > from || phase == .leave || phase == .missed {
                let minutes = Words.minutes(leg.travelSeconds)
                out.append(RaceAlert(id: "leave-\(i)", date: leg.leaveBy, title: "Leave now for \(place)",
                                     body: "\(minutes) min of travel. \(runnerNames) should be there at \(time(leg.firstRunner))."))
            }
            out.append(RaceAlert(id: "look-\(i)", date: leg.firstRunner.addingTimeInterval(-180), title: "Look for \(runnerNames)",
                                 body: "The expected time at \(place) is \(time(leg.firstRunner))."))
        }
        return out.filter { $0.date > now }.sorted { $0.date < $1.date }
    }
}
