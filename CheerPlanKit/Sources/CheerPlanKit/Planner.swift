import Foundation

public enum LegStatus: Int, Codable, Sendable, Comparable {
    case comfortable, tight, impossible
    public static func < (a: LegStatus, b: LegStatus) -> Bool { a.rawValue < b.rawValue }
}

/// One trip to a spot, and the answer to the question: can the supporter be there in time?
public struct LegCheck: Sendable, Identifiable {
    public let spot: Spot
    public let route: Route?
    /// The earliest time at which the supporter can leave. Nil for the first trip.
    public let free: Date?
    public let firstRunner: Date
    public let lastRunner: Date
    public let leaveBy: Date
    public let spareSeconds: Double
    public let status: LegStatus
    /// False when the supporter has a start place, but no route to this spot exists. Then no time to leave is known.
    public var leaveIsKnown: Bool { route != nil || status != .impossible }

    /// The result for a supporter who leaves at this time, such as after a missed spot.
    public func leaving(at now: Date) -> LegCheck {
        guard let route else { return self }
        let spare = firstRunner.timeIntervalSince(now) - route.seconds, buffer = Planner.buffer(route.seconds)
        return LegCheck(spot: spot, route: route, free: now, firstRunner: firstRunner, lastRunner: lastRunner,
                        leaveBy: max(now, firstRunner.addingTimeInterval(-route.seconds - buffer)), spareSeconds: spare,
                        status: spare < 0 ? .impossible : spare < buffer ? .tight : .comfortable)
    }

    public var id: UUID { spot.id }
    public var travelSeconds: Double { route?.seconds ?? 0 }

    public var words: String {
        if !leaveIsKnown { return t("No open route", "Geen open route") }
        if free == nil { return t("Leave in time", "Vertrek op tijd") }
        let m = Int((abs(spareSeconds) / 60).rounded(.down))
        if spareSeconds < 0 { return t("\(m + 1) min too late", "\(m + 1) min te laat") }
        return t("\(m) min spare", "\(m) min over") + (status == .tight ? t(", tight", ", krap") : "")
    }
}

public struct Repair: Identifiable, Sendable {
    public enum Kind: Sendable, Hashable { case mode(TravelMode), move(Double), skip }
    public let kind: Kind
    public let spots: [Spot]
    /// The result for the changed leg. Nil when the spot is not in the plan any more.
    public let leg: LegCheck?
    public var id: Kind { kind }
}

/// Keeps the routes of one street network, so that a change of one trip does not calculate the other trips again.
public final class RouteMemory: @unchecked Sendable {
    private let lock = NSLock()
    private var routes: [Planner.RouteKey: Route?] = [:]

    public init() {}

    func route(_ key: Planner.RouteKey, find: () -> Route?) -> Route? {
        if let known = lock.withLock({ routes[key] }) { return known }
        let new = find()
        lock.withLock {
            if routes.count > 400 { routes = [:] }
            routes[key] = .some(new)
        }
        return new
    }
}

public struct Planner: Sendable {
    public let router: Router?
    private let memory: RouteMemory

    public init(router: Router?, memory: RouteMemory = RouteMemory()) {
        self.router = router
        self.memory = memory
    }


    /// A comfortable trip has 10% of the travel time left, and at least 2 minutes.
    public static func buffer(_ seconds: Double) -> Double { max(120, seconds * 0.1) }

    func route(from a: Coordinate, to b: Coordinate, mode: TravelMode, car: Coordinate?) -> Route? {
        guard let router else { return .estimate(from: a, to: b, mode: mode) }
        return memory.route(RouteKey(from: a, to: b, mode: mode, car: car)) { router.route(from: a, to: b, mode: mode, car: car) }
    }

    public func check(_ race: Race) -> [LegCheck] { check(race, spots: race.spots) }

    public func check(_ race: Race, spots: [Spot]) -> [LegCheck] {
        var out: [LegCheck] = [], car: Coordinate?
        for (i, spot) in spots.enumerated() {
            // On race day, the car is where the supporter really parked it.
            if let session = race.session, i == session.index, let real = session.car { car = real }
            let to = race.course.coordinate(at: spot.metres)
            var from = i == 0 ? race.home?.coordinate : race.course.coordinate(at: spots[i - 1].metres)
            // After a skipped spot, the supporter is still at the spot before it.
            if i > 0, let session = race.session, i == session.index, session.phase != .finished {
                from = session.visited.map(race.course.coordinate(at:)) ?? race.home?.coordinate ?? from
            }
            let route = from.flatMap { self.route(from: $0, to: to, mode: spot.mode, car: spot.mode == .drive ? car : nil) }
            if spot.mode == .drive, let p = route?.parking { car = p }
            out.append(Self.leg(race, spots: spots, index: i, route: route, hasStart: from != nil))
        }
        return out
    }

    struct RouteKey: Hashable, Sendable {
        let from: Coordinate, to: Coordinate, mode: TravelMode, car: Coordinate?
    }

    static func leg(_ race: Race, spots: [Spot], index i: Int, route: Route?, hasStart: Bool = true) -> LegCheck {
        let spot = spots[i], first = race.firstArrival(at: spot.metres), last = race.lastArrival(at: spot.metres)
        let travel = route?.seconds ?? 0, buffer = buffer(travel)
        guard i > 0 else {
            // Never give a time to leave when the route is not known.
            if hasStart, route == nil {
                return LegCheck(spot: spot, route: nil, free: nil, firstRunner: first, lastRunner: last, leaveBy: first, spareSeconds: 0, status: .impossible)
            }
            return LegCheck(spot: spot, route: route, free: nil, firstRunner: first, lastRunner: last,
                            leaveBy: first.addingTimeInterval(-travel - buffer - 180), spareSeconds: buffer + 180, status: .comfortable)
        }
        let free = race.lastArrival(at: spots[i - 1].metres).addingTimeInterval(30)
        let spare = first.timeIntervalSince(free) - travel
        let status: LegStatus = route == nil || spare < 0 ? .impossible : spare < buffer ? .tight : .comfortable
        return LegCheck(spot: spot, route: route, free: free, firstRunner: first, lastRunner: last,
                        leaveBy: max(free, first.addingTimeInterval(-travel - buffer)), spareSeconds: spare, status: status)
    }

    // MARK: Suggested plan

    /// Places that supporters know: each kilometre, the halfway point of a marathon and the finish.
    static func candidates(_ course: Course) -> [(metres: Double, value: Double)] {
        var out: [(metres: Double, value: Double)] = []
        var m = 1000.0
        while m < course.length - 700 {
            out.append((m, m.truncatingRemainder(dividingBy: 5000) == 0 ? 1.12 : 1))
            m += 1000
        }
        if course.length > 30_000 { out.append((21_097.5, 1.12)) }
        out.sort { $0.metres < $1.metres }
        return out + [(course.length, 1.6)]
    }

    /// The plan with the most sightings for which each trip is comfortable.
    public func suggest(_ race: Race, mode: TravelMode) -> [Spot] {
        // On foot, two spots close together are often the only possible plan.
        // In a short race, a larger gap leaves only the finish.
        let minimumGap = min(mode == .walk ? 1500 : 3000, max(800, race.course.length / 5))
        let all = Self.candidates(race.course), place = all.map { race.course.coordinate(at: $0.metres) }
        let first = all.map { race.firstArrival(at: $0.metres) }, last = all.map { race.lastArrival(at: $0.metres) }
        let end = last[last.count - 1]
        let targets = router.map { r in place.map { r.arrival(at: $0, mode: mode) } }
        func times(from c: Coordinate, limit: Double, _ range: Range<Int>) -> [Double?] {
            guard let router, let targets else {
                return range.map { Route.estimate(from: c, to: place[$0], mode: mode).seconds }
            }
            guard let tree = router.tree(from: c, mode: mode, limit: limit) else { return range.map { _ in nil } }
            return range.map { router.seconds(in: tree, to: targets[$0]) }
        }
        var score = [Double](repeating: 0, count: all.count), previous = [Int](repeating: -1, count: all.count)
        let fromHome = race.home.map { times(from: $0.coordinate, limit: 3 * 3600, 0..<all.count) }
        for i in all.indices {
            // Without a start place, each spot can be the first one.
            let travel = fromHome.map { $0[i] } ?? 0
            score[i] = travel.map { all[i].value - $0 / 60 * 0.004 } ?? -.infinity
        }
        for i in all.indices where score[i].isFinite {
            let later = (i + 1)..<all.count
            if later.isEmpty { continue }
            let t = times(from: place[i], limit: end.timeIntervalSince(last[i]), later)
            for j in later where all[j].metres - all[i].metres >= minimumGap {
                guard let s = t[j - later.lowerBound], s.isFinite else { continue }
                let time = first[j].timeIntervalSince(last[i]) - 30
                guard time >= s + Self.buffer(s) else { continue }
                let value = score[i] + all[j].value - s / 60 * 0.004
                if value > score[j] {
                    score[j] = value
                    previous[j] = i
                }
            }
        }
        guard var i = score.indices.max(by: { score[$0] < score[$1] }), score[i].isFinite else { return [] }
        var out: [Spot] = []
        while true {
            out.append(Spot(metres: all[i].metres, mode: mode))
            if previous[i] < 0 { break }
            i = previous[i]
        }
        return out.reversed()
    }

    // MARK: Repairs

    /// Changes that make one trip possible and that do not break another trip.
    public func repairs(_ race: Race, index i: Int) -> [Repair] {
        guard race.spots.indices.contains(i) else { return [] }
        let before = check(race), bad = before.filter { $0.status == .impossible }.count, now = before[i].status
        func test(_ spots: [Spot]) -> LegCheck? {
            let after = check(race, spots: spots)
            let fine = after.filter { $0.status == .impossible }.count <= (now == .impossible ? bad - 1 : bad)
            return fine && after[i].status < now ? after[i] : nil
        }
        var out: [Repair] = []
        for mode in TravelMode.allCases where mode != race.spots[i].mode {
            var s = race.spots
            s[i].mode = mode
            if let leg = test(s) { out.append(Repair(kind: .mode(mode), spots: s, leg: leg)) }
        }
        let low = (i > 0 ? race.spots[i - 1].metres : 0) + 1000
        let high = i + 1 < race.spots.count ? race.spots[i + 1].metres - 1000 : race.course.length
        search: for step in stride(from: 1000.0, through: race.course.length, by: 1000) {
            for m in [race.spots[i].metres + step, race.spots[i].metres - step] where m >= low && m <= high {
                var s = race.spots
                s[i].metres = (m / 500).rounded() * 500
                if let leg = test(s), leg.status == .comfortable {
                    out.append(Repair(kind: .move(s[i].metres), spots: s, leg: leg))
                    break search
                }
            }
        }
        if race.spots.count > 1 {
            var s = race.spots
            s.remove(at: i)
            out.append(Repair(kind: .skip, spots: s, leg: nil))
        }
        return out
    }
}
