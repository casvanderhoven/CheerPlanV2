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
    /// The spare time for which the supporter leaves early.
    let buffer: Double
    /// False when the supporter has a start place, but no route to this spot exists. Then no time to leave is known.
    public var leaveIsKnown: Bool { route != nil || status != .impossible }

    /// The result for a supporter who leaves at this time, such as after a missed spot.
    public func leaving(at now: Date) -> LegCheck {
        guard let route else { return self }
        let spare = firstRunner.timeIntervalSince(now) - route.seconds
        return LegCheck(spot: spot, route: route, free: now, firstRunner: firstRunner, lastRunner: lastRunner,
                        leaveBy: max(now, firstRunner.addingTimeInterval(-route.seconds - buffer)), spareSeconds: spare,
                        status: Planner.status(spare, travel: route.seconds), buffer: buffer)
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


    /// The spare time that a suggested trip needs.
    public static func buffer(_ seconds: Double, _ busy: Travel.Busy = .normal) -> Double {
        switch busy {
        case .calm: max(900, seconds * 0.5)
        case .normal: max(480, seconds * 0.3)
        case .most: max(120, seconds * 0.1)
        }
    }

    /// A trip is tight with less than 5 minutes or 15% of the travel time left, also when the supporter asked for a busy day.
    static func status(_ spare: Double, travel: Double) -> LegStatus {
        spare < 0 ? .impossible : spare < max(300, travel * 0.15) ? .tight : .comfortable
    }

    func route(_ race: Race, from a: Coordinate, to b: Coordinate, spot: Spot, car: Coordinate?) -> Route? {
        let own = spot.own.flatMap { $0.fits(a, b) ? $0.seconds : nil }
        return route(from: a, to: b, mode: spot.mode, car: car, pace: race.rules.pace, own: spot.mode == .transit ? own : nil)
    }

    private func route(from a: Coordinate, to b: Coordinate, mode: TravelMode, car: Coordinate?, pace: Double, own: Double? = nil) -> Route? {
        guard let router, mode != .transit else { return .estimate(from: a, to: b, mode: mode, pace: pace, own: own) }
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
            let route = from.flatMap { self.route(race, from: $0, to: to, spot: spot, car: spot.mode == .drive ? car : nil) }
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
        let travel = route?.seconds ?? 0, buffer = buffer(travel, race.busy)
        guard i > 0 else {
            // Never give a time to leave when the route is not known.
            if hasStart, route == nil {
                return LegCheck(spot: spot, route: nil, free: nil, firstRunner: first, lastRunner: last, leaveBy: first, spareSeconds: 0, status: .impossible, buffer: buffer)
            }
            return LegCheck(spot: spot, route: route, free: nil, firstRunner: first, lastRunner: last,
                            leaveBy: first.addingTimeInterval(-travel - buffer - 180), spareSeconds: buffer + 180, status: .comfortable, buffer: buffer)
        }
        let free = race.lastArrival(at: spots[i - 1].metres).addingTimeInterval(30)
        let spare = first.timeIntervalSince(free) - travel
        let status = route == nil ? .impossible : status(spare, travel: travel)
        // The time from Apple Maps has the wait for a metro after this moment. A later departure can miss that metro.
        let leavesNow = spot.mode == .transit && spot.own?.checked != nil && route?.isEstimate == false
        return LegCheck(spot: spot, route: route, free: free, firstRunner: first, lastRunner: last,
                        leaveBy: leavesNow ? free : max(free, first.addingTimeInterval(-travel - buffer)), spareSeconds: spare, status: status, buffer: buffer)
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

    /// One trip by metro or train for which the plan needs a time.
    public struct TransitTrip: Hashable, Sendable {
        public let from: Coordinate, to: Coordinate
        /// The time at which the supporter must arrive for the first trip, and at which the supporter can leave for the other trips.
        public let at: Date
        public let arrives: Bool
    }

    /// The trips by metro or train whose time is an estimate, too old, or for another moment of the day.
    /// A time that the supporter typed always stays.
    public func transitTrips(_ race: Race, spots: [Spot], now: Date = .now) -> [TransitTrip] {
        check(race, spots: spots).enumerated().compactMap { i, leg in
            guard leg.spot.mode == .transit, let from = i > 0 ? race.course.coordinate(at: spots[i - 1].metres) : race.home?.coordinate else { return nil }
            let to = race.course.coordinate(at: leg.spot.metres)
            // Before the first spot, the supporter wants to arrive early. The smallest spare time never gives a departure that is too late.
            let at = leg.free ?? leg.firstRunner.addingTimeInterval(-Self.buffer(0, race.busy) - 180)
            if let own = leg.spot.own, own.fits(from, to) {
                guard let checked = own.checked, let old = own.at else { return nil }
                let age = now.timeIntervalSince(checked), left = race.start.timeIntervalSince(now)
                if abs(old.timeIntervalSince(at)) < 300, age < (left < 2 * 86_400 ? 3 * 3600 : 86_400) { return nil }
            }
            return TransitTrip(from: from, to: to, at: at, arrives: leg.free == nil)
        }
    }

    /// The best plan for the way in which this supporter wants to travel.
    /// `known` has the times from Apple Maps. With `looksUp`, a plan with estimates for the metro may win, so that the app can look up its times.
    public func suggest(_ race: Race, known: [Spot.OwnTime] = [], looksUp: Bool = false) -> [Spot] {
        suggest(race, travel: race.travel ?? Travel(modes: [race.draft?.mode ?? .cycle]), known, looksUp)
    }

    public func suggest(_ race: Race, mode: TravelMode) -> [Spot] { suggest(race, travel: Travel(modes: [mode], busy: race.busy), [], false) }

    private func suggest(_ race: Race, travel: Travel, _ known: [Spot.OwnTime], _ looksUp: Bool) -> [Spot] {
        // A bicycle stays with the supporter the whole day, and so does a car. Walking and the metro go together.
        var groups = [travel.modes.filter { $0 == .walk || $0 == .transit }]
        groups += travel.modes.filter { $0 == .cycle || $0 == .drive }.map { [$0] }
        groups.removeAll { $0.isEmpty }
        let plans = groups.map { best(race, $0, travel.busy, known) }
        // The times of a metro are estimates. They must give clearly more than a way with known streets.
        func value(_ p: (score: Double, spots: [Spot])) -> Double { p.score - (!looksUp && p.spots.contains { $0.mode == .transit && $0.own == nil } ? 1 : 0) }
        guard let first = plans.max(by: { value($0) < value($1) }) else { return [] }
        return first.spots.contains { $0.mode == .drive } ? leavingTheCar(race, first.spots) : first.spots
    }

    /// A short trip is easier on foot, when the car can stay where it is.
    private func leavingTheCar(_ race: Race, _ spots: [Spot]) -> [Spot] {
        var out = spots
        for i in out.indices.dropFirst() {
            var test = out
            test[i].mode = .walk
            let before = check(race, spots: out), after = check(race, spots: test)
            let isShort = after[i].route.map { $0.seconds < max(900, before[i].travelSeconds + 300) } ?? false
            let fits = zip(after, before).allSatisfy { $0.status <= $1.status && $0.spareSeconds >= Self.buffer($0.travelSeconds, race.busy) || $0.free == nil }
            if isShort && fits { out = test }
        }
        return out
    }

    /// The plan with the most sightings for which each trip has enough time left.
    private func best(_ race: Race, _ modes: [TravelMode], _ busy: Travel.Busy, _ known: [Spot.OwnTime]) -> (score: Double, spots: [Spot]) {
        // On foot, two spots close together are often the only possible plan.
        // In a short race, a larger gap leaves only the finish.
        let usual = modes == [.walk] ? 1500.0 : 3000
        let minimumGap = min(busy == .calm ? usual * 1.5 : usual, max(800, race.course.length / 5))
        // On a calm day, one more spot must be worth the trip.
        let cost = busy == .calm ? 0.02 : 0.004
        let all = Self.candidates(race.course), place = all.map { race.course.coordinate(at: $0.metres) }
        let first = all.map { race.firstArrival(at: $0.metres) }, last = all.map { race.lastArrival(at: $0.metres) }
        let end = last[last.count - 1]
        let targets = router.map { r in modes.map { m in m == .transit ? [] : place.map { r.arrival(at: $0, mode: m) } } }
        typealias Trip = (mode: TravelMode, seconds: Double, own: Spot.OwnTime?)
        func times(from c: Coordinate, limit: Double, _ range: Range<Int>) -> [Trip?] {
            var out = [Trip?](repeating: nil, count: range.count)
            for (k, mode) in modes.enumerated() {
                let tree = mode == .transit ? nil : router?.tree(from: c, mode: mode, limit: limit)
                for (n, j) in range.enumerated() {
                    let s: Double?, own = mode == .transit ? known.last { $0.fits(c, place[j]) } : nil
                    if let router, let targets, mode != .transit {
                        s = tree.flatMap { router.seconds(in: $0, to: targets[k][j]) }
                    } else { s = Route.estimate(from: c, to: place[j], mode: mode, pace: race.rules.pace, own: own?.seconds).seconds }
                    guard let s, s.isFinite else { continue }
                    // The time of a metro is an estimate. A walk that is a little slower is more certain.
                    func value(_ m: TravelMode, _ s: Double) -> Double { m == .walk ? s - 420 : s }
                    if let old = out[n], value(old.mode, old.seconds) <= value(mode, s) { continue }
                    out[n] = (mode, s, own)
                }
            }
            return out
        }
        var score = [Double](repeating: 0, count: all.count), previous = [Int](repeating: -1, count: all.count)
        var by = [TravelMode](repeating: modes[0], count: all.count), own = [Spot.OwnTime?](repeating: nil, count: all.count)
        let fromHome = race.home.map { times(from: $0.coordinate, limit: 3 * 3600, 0..<all.count) }
        for i in all.indices {
            // Without a start place, each spot can be the first one.
            guard let fromHome else {
                score[i] = all[i].value
                continue
            }
            score[i] = fromHome[i].map { all[i].value - $0.seconds / 60 * cost } ?? -.infinity
            by[i] = fromHome[i]?.mode ?? modes[0]
            own[i] = fromHome[i]?.own
        }
        for i in all.indices where score[i].isFinite {
            let later = (i + 1)..<all.count
            if later.isEmpty { continue }
            let t = times(from: place[i], limit: end.timeIntervalSince(last[i]), later)
            for j in later where all[j].metres - all[i].metres >= minimumGap {
                guard let trip = t[j - later.lowerBound] else { continue }
                let time = first[j].timeIntervalSince(last[i]) - 30
                // Without a timetable, a trip by metro needs more room.
                guard time >= trip.seconds + Self.buffer(trip.seconds, busy) + (trip.mode == .transit && trip.own == nil ? 300 : 0) else { continue }
                let value = score[i] + all[j].value - trip.seconds / 60 * cost
                if value > score[j] {
                    score[j] = value
                    previous[j] = i
                    by[j] = trip.mode
                    own[j] = trip.own
                }
            }
        }
        guard var i = score.indices.max(by: { score[$0] < score[$1] }), score[i].isFinite else { return (-.infinity, []) }
        let total = score[i]
        var out: [Spot] = []
        while true {
            var spot = Spot(metres: all[i].metres, mode: by[i])
            spot.own = own[i]
            out.append(spot)
            if previous[i] < 0 { break }
            i = previous[i]
        }
        return (total, out.reversed())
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
        // Offer only what this supporter can use. Everyone can walk.
        let usable = race.travel.map { t in TravelMode.allCases.filter { $0 == .walk || t.modes.contains($0) } } ?? TravelMode.onStreets
        for mode in usable where mode != race.spots[i].mode {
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
