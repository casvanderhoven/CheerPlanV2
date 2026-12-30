import Foundation

public struct RouteStep: Hashable, Sendable, Codable {
    public enum Kind: String, Hashable, Sendable, Codable { case depart, turn, car, park, arrive }
    public var kind: Kind
    /// -180...180 degrees, positive is right.
    public var angle: Double
    public var road: String
    /// Distance from the start of the route, in metres.
    public var at: Double
    public var coordinate: Coordinate
    /// Only for parking: the name of the car park. Nil when the map shows no car park here.
    public var place: String?

    public var action: String {
        switch kind {
        case .depart: return t("Start", "Start")
        case .car: return t("Get in your car, then drive", "Stap in je auto en rijd dan")
        case .park:
            guard let place else { return t("Look for a place to park, then walk", "Zoek een parkeerplek en loop dan") }
            return t("Park at \(place.isEmpty ? "the car park" : place), then walk", "Parkeer bij \(place.isEmpty ? "de parkeerplaats" : place) en loop dan")
        case .arrive: return t("You are at the spot", "Je bent bij de plek")
        case .turn:
            let a = abs(angle), side = angle < 0 ? t("left", "links") : t("right", "rechts")
            if a < 25 { return t("Continue", "Ga rechtdoor") }
            if a < 55 { return t("Keep \(side)", "Houd \(side) aan") }
            if a > 150 { return t("Turn around", "Keer om") }
            return a > 115 ? t("Turn sharp \(side)", "Sla scherp \(side)af") : t("Turn \(side)", "Sla \(side)af")
        }
    }

    /// The complete instruction, such as "Turn right onto the cycle path".
    public var sentence: String {
        if road.isEmpty || kind == .arrive { return action }
        return "\(action) \(kind == .turn ? t("onto", "naar") : kind == .depart ? t("on", "op") : t("on", "over")) \(road)"
    }

    public var symbol: String {
        switch kind {
        case .depart: return "arrow.up"
        case .car: return "car"
        case .park: return "parkingsign"
        case .arrive: return "mappin"
        case .turn:
            let a = abs(angle), side = angle < 0 ? "left" : "right"
            if a < 25 { return "arrow.up" }
            if a < 55 { return "arrow.up.\(side)" }
            return a > 150 ? "arrow.uturn.\(side)" : "arrow.turn.up.\(side)"
        }
    }
}

public struct CourseCrossing: Hashable, Sendable, Codable {
    public var at: Double
    public var coordinate: Coordinate
    public var road: String
}

public struct Route: Hashable, Sendable, Codable {
    public var mode: TravelMode
    public var line: [Coordinate]
    /// Distance from the start for each point of the line.
    public var cumulative: [Double]
    /// Travel time without the time to get ready or to park.
    public var movingSeconds: Double
    public var steps: [RouteStep]
    public var crossings: [CourseCrossing]
    /// The place of the parked car.
    public var parking: Coordinate?
    /// The travel time in seconds for each point of the line, without the time to get ready or to park.
    public var clock: [Double] = []
    /// Only for a car: the distance at which the supporter gets in the car, and at which they park.
    public var carAt: Double?
    public var parkAt: Double?
    /// Positive: the supporter arrives on the right side of the runners. Nil: not clear.
    public var side: Double?
    /// True when no street data was available and the time is only an estimate.
    public var isEstimate: Bool

    public var length: Double { cumulative.last ?? 0 }
    public var seconds: Double { movingSeconds + mode.fixedSeconds }

    public func coordinate(at metres: Double) -> Coordinate {
        guard line.count > 1 else { return line.first ?? Coordinate(lat: 0, lon: 0) }
        let m = min(max(0, metres), length)
        let i = min(line.count - 2, max(0, (cumulative.firstIndex { $0 > m } ?? line.count) - 1))
        let span = cumulative[i + 1] - cumulative[i], t = span == 0 ? 0 : (m - cumulative[i]) / span
        let a = line[i], b = line[i + 1]
        return Coordinate(lat: a.lat + (b.lat - a.lat) * t, lon: a.lon + (b.lon - a.lon) * t)
    }

    /// Where the supporter parks the car or the bicycle.
    private var stopAt: Double { parkAt ?? max(0, length - 25) }

    /// The time between the departure and this place.
    public func elapsed(at metres: Double) -> Double { seconds - remainingSeconds(from: metres) }

    /// The time from here to the end, with the time to park when that comes later.
    public func remainingSeconds(from metres: Double) -> Double {
        let extra = metres < stopAt ? mode.fixedSeconds : 0
        return movingSeconds - moving(at: metres) + extra
    }

    /// How far the supporter is after this time. Practice uses it as the position.
    public func metres(after seconds: Double) -> Double {
        guard clock.count == line.count, clock.count > 1 else { return length * min(1, max(0, seconds / max(1, movingSeconds))) }
        var s = max(0, seconds)
        let park = moving(at: stopAt)
        if s > park { s = max(park, s - mode.fixedSeconds) }
        guard let i = clock.firstIndex(where: { $0 > s }), i > 0 else { return s <= 0 ? 0 : length }
        let span = clock[i] - clock[i - 1]
        return cumulative[i - 1] + (cumulative[i] - cumulative[i - 1]) * (span == 0 ? 0 : (s - clock[i - 1]) / span)
    }

    func moving(at metres: Double) -> Double {
        guard clock.count == line.count, clock.count > 1 else { return movingSeconds * min(1, max(0, metres / max(1, length))) }
        guard let i = cumulative.firstIndex(where: { $0 > metres }) else { return movingSeconds }
        if i == 0 { return 0 }
        let span = cumulative[i] - cumulative[i - 1]
        return clock[i - 1] + (clock[i] - clock[i - 1]) * (span == 0 ? 0 : (metres - cumulative[i - 1]) / span)
    }

    /// How the supporter moves at this place of the route.
    public func mode(at metres: Double) -> TravelMode {
        guard mode == .drive else { return mode }
        return metres < carAt ?? 0 || metres >= parkAt ?? .infinity ? .walk : .drive
    }

    public func bearing(at metres: Double) -> Double {
        coordinate(at: max(0, metres - 6)).bearing(to: coordinate(at: min(length, metres + 14)))
    }

    /// Where a position is on the route. `after` prevents a jump back when a route passes the same place twice.
    public func progress(of c: Coordinate, after: Double = 0) -> (metres: Double, offset: Double) {
        let plane = LocalPlane(origin: c), p = Vec(x: 0, y: 0)
        var best = (metres: after, offset: Double.infinity), score = Double.infinity
        guard line.count > 1 else { return (0, line.first?.distance(to: c) ?? .infinity) }
        for i in 0..<(line.count - 1) where cumulative[i + 1] >= after - 40 {
            let n = Geometry.nearest(on: plane.point(line[i]), plane.point(line[i + 1]), to: p)
            let m = cumulative[i] + n.t * (cumulative[i + 1] - cumulative[i])
            // A place far ahead must be clearly better than a place close to the last position.
            let s = n.distance + max(0, m - after - 400) * 0.05
            if s < score {
                score = s
                best = (m, n.distance)
            }
        }
        return best
    }

    public func nextStep(after metres: Double) -> RouteStep? { steps.first { $0.kind != .depart && $0.at > metres + 5 } ?? steps.last }

    /// The last place on this route before a closed road, for a supporter who already is on that road.
    public func entry(to closed: [Coordinate], before metres: Double) -> Double {
        var m = metres
        while m > 0 {
            let c = coordinate(at: m), plane = LocalPlane(origin: c)
            let near = zip(closed, closed.dropFirst()).map { a, b in
                Geometry.nearest(on: plane.point(a), plane.point(b), to: Vec(x: 0, y: 0)).distance
            }.min() ?? .infinity
            if near > 4 {
                // Stop at the junction, not past it.
                if m < metres, near < 9 { m += near }
                break
            }
            m -= 4
        }
        return max(0, m)
    }

    /// This route, after the way back along an old route. The supporter turns around at `from`, and this route starts at `to`.
    public func afterReturn(along old: Route, from: Double, to: Double) -> Route {
        guard from - to > 10, let first = line.first else { return self }
        let middle = zip(old.line, old.cumulative).filter { $0.1 > to + 1 && $0.1 < from - 1 }.map(\.0)
        let back = [old.coordinate(at: from)] + middle.reversed() + [old.coordinate(at: to)]
        var total = [0.0]
        for (a, b) in zip(back, back.dropFirst() + [first]) { total.append(total[total.count - 1] + a.distance(to: b)) }
        let shift = total[total.count - 1]
        var r = self
        r.line = back + line
        r.cumulative = total + cumulative.dropFirst().map { $0 + shift }
        let extra = max(0, old.moving(at: from) - old.moving(at: to))
        r.movingSeconds += extra
        if r.clock.count == line.count {
            r.clock = total.map { $0 / max(1, shift) * extra } + clock.dropFirst().map { $0 + extra }
        }
        r.carAt = carAt.map { $0 + shift }
        r.parkAt = parkAt.map { $0 + shift }
        r.steps = steps.map { s in
            var s = s
            s.at += shift
            return s
        }
        if let i = r.steps.firstIndex(where: { $0.kind == .depart }) {
            let a = r.coordinate(at: max(0, shift - 18)).bearing(to: first), b = first.bearing(to: r.coordinate(at: min(r.length, shift + 18)))
            r.steps[i].kind = .turn
            r.steps[i].angle = Geometry.turn(from: a, to: b)
        }
        r.steps.insert(RouteStep(kind: .turn, angle: 180, road: "", at: 0, coordinate: back[0]), at: 0)
        r.crossings = crossings.map { c in
            var c = c
            c.at += shift
            return c
        }
        return r
    }

    /// `own` is a travel time that the supporter looked up.
    public static func estimate(from a: Coordinate, to b: Coordinate, mode: TravelMode, pace: Double = 1, own: Double? = nil) -> Route {
        let d = a.distance(to: b) * 1.35, v = mode == .walk ? 1.3 * pace : mode == .cycle ? 3.6 * pace : 7.0
        // Metro or train: the walk to the station, the wait and the walk to the spot come before and after the ride.
        let seconds = own ?? (mode == .transit ? transitFixedSeconds / pace + d / 9 : d / v)
        return Route(mode: mode, line: [a, b], cumulative: [0, a.distance(to: b)], movingSeconds: seconds, steps: [
            RouteStep(kind: .depart, angle: 0, road: "", at: 0, coordinate: a),
            RouteStep(kind: .arrive, angle: 0, road: "", at: a.distance(to: b), coordinate: b)
        ], crossings: [], parking: nil, side: nil, isEstimate: own == nil)
    }

    static let transitFixedSeconds = 900.0
}

public struct Router: Sendable {
    /// The average wait for a safe gap between the runners.
    public static let crossingSeconds = 60.0
    static let approach = 1.2
    static let streetParkingSeconds = 180.0
    /// A junction costs a little time. This also keeps the route simple.
    static func junction(_ mode: TravelMode) -> Double { mode == .drive ? 4 : 1.5 }

    public let graph: RoadGraph
    public init(graph: RoadGraph) { self.graph = graph }

    /// All shortest routes from one place in one travel mode.
    public struct Tree: Sendable {
        let mode: TravelMode
        let origin: Coordinate
        let main: Search
        /// Only for a car: the walk from the origin to the car.
        let access: Search?
    }

    struct Search: Sendable {
        var seconds: [Double]
        var previous: [Int32]

        func path(to node: Int) -> [Int] {
            var out = [node], n = previous[node]
            while n >= 0 {
                out.append(Int(n))
                n = previous[Int(n)]
            }
            return out.reversed()
        }
    }

    func tree(from origin: Coordinate, mode: TravelMode, car: Coordinate? = nil, limit: Double = .infinity, goals: Arrival? = nil) -> Tree? {
        guard mode == .drive else {
            let start = graph.entries(near: origin, mode: mode)
            return start.isEmpty ? nil : Tree(mode: mode, origin: origin, main: search(start.map { ($0.node, $0.distance / Self.approach) }, mode, limit: limit, goals: goals), access: nil)
        }
        let walk = search(graph.entries(near: origin, mode: .walk).map { ($0.node, $0.distance / Self.approach) }, .walk, limit: 1500)
        var start: [(Int, Double)] = []
        for e in graph.entries(near: car ?? origin, mode: .drive, reach: 900) {
            // Without a street connection on foot, use the direct distance.
            let onFoot = walk.seconds[e.node]
            start.append((e.node, onFoot.isFinite ? onFoot : origin.distance(to: graph.network.coordinate(e.node)) * 1.4 / Self.approach))
        }
        return start.isEmpty ? nil : Tree(mode: mode, origin: origin, main: search(start, .drive, limit: limit, goals: goals), access: walk)
    }

    public func route(from origin: Coordinate, to target: Coordinate, mode: TravelMode, car: Coordinate? = nil) -> Route? {
        let arrival = arrival(at: target, mode: mode)
        guard let tree = tree(from: origin, mode: mode, car: car, goals: arrival) else { return nil }
        return route(in: tree, to: arrival)
    }

    /// The nodes from which a target can be reached, with the time for the last part.
    struct Arrival: Sendable {
        let target: Coordinate
        let nodes: [(node: Int, seconds: Double)]
        /// Only for a car: the car parks among these nodes. An empty list means that the map has no car parks.
        var carParks: [Int32: String] = [:]
        /// Only for a car: the walk from the parked car to the spot.
        let back: Search?

        /// The value of the last part. A supporter prefers a shorter walk to a slightly faster trip by car.
        /// A place in a street is not sure, so a car park may be a little further away.
        func value(_ node: Int, _ seconds: Double) -> Double {
            guard back != nil else { return seconds }
            return seconds * 1.2 + (carParks.isEmpty || carParks[Int32(node)] != nil ? 0 : Router.streetParkingSeconds)
        }
    }

    func arrival(at target: Coordinate, mode: TravelMode) -> Arrival {
        if mode != .drive {
            return Arrival(target: target, nodes: graph.entries(near: target, mode: mode).map { ($0.node, $0.distance / Self.approach) }, back: nil)
        }
        // Drive close to the spot, park outside the closed course, and walk the last part.
        let back = search(graph.entries(near: target, mode: .walk).map { ($0.node, $0.distance / Self.approach) }, .walk, limit: 1500)
        return Arrival(target: target, nodes: back.seconds.indices.filter { back.seconds[$0].isFinite && graph.canPark[$0] }.map { ($0, back.seconds[$0]) },
                       carParks: graph.carParks, back: back)
    }

    private func best(in tree: Tree, to arrival: Arrival) -> (node: Int, seconds: Double)? {
        var best: (node: Int, seconds: Double)?, low = Double.infinity
        for (n, s) in arrival.nodes where tree.main.seconds[n].isFinite {
            let v = tree.main.seconds[n] + arrival.value(n, s)
            if v < low {
                low = v
                best = (n, tree.main.seconds[n] + s)
            }
        }
        return best
    }

    func seconds(in tree: Tree, to arrival: Arrival) -> Double? { best(in: tree, to: arrival).map { $0.seconds + tree.mode.fixedSeconds } }

    public func route(in tree: Tree, to target: Coordinate) -> Route? {
        route(in: tree, to: arrival(at: target, mode: tree.mode))
    }

    private func route(in tree: Tree, to arrival: Arrival) -> Route? {
        let target = arrival.target
        guard let end = best(in: tree, to: arrival) else { return nil }
        let path = tree.main.path(to: end.node)
        guard tree.mode == .drive, let back = arrival.back else {
            return describe(path, origin: tree.origin, target: target, mode: tree.mode, seconds: end.seconds, parkAt: nil)
        }
        let access = tree.access.map { $0.seconds[path[0]].isFinite ? $0.path(to: path[0]) : [path[0]] } ?? [path[0]]
        let walk = Array(back.path(to: end.node).reversed())
        return describe(access + path.dropFirst() + walk.dropFirst(), origin: tree.origin, target: target, mode: .drive,
                        seconds: end.seconds, carAt: access.count > 1 ? access.count - 1 : nil, parkAt: access.count + path.count - 2)
    }

    /// With `goals`, the search stops when no other node can give a better route.
    func search(_ start: [(Int, Double)], _ mode: TravelMode, limit: Double = .infinity, goals: Arrival? = nil) -> Search {
        let n = graph.position.count
        var goal: [Int: Double] = [:], best = Double.infinity
        for (node, s) in goals?.nodes ?? [] { goal[node] = min(goal[node] ?? .infinity, goals?.value(node, s) ?? s) }
        var out = Search(seconds: .init(repeating: .infinity, count: n), previous: .init(repeating: -1, count: n))
        var heap = Heap(), done = [Bool](repeating: false, count: n)
        for (node, s) in start where s < out.seconds[node] {
            out.seconds[node] = s
            heap.push(s, Int32(node))
        }
        while let (s, node) = heap.pop() {
            let u = Int(node)
            if done[u] { continue }
            if s >= best { break }
            done[u] = true
            if let last = goal[u] { best = min(best, s + last) }
            if s > limit {
                out.seconds[u] = .infinity
                continue
            }
            let list = graph.edges(of: u)
            for e in list {
                let v = Int(e.to)
                if done[v] { continue }
                guard let c = graph.cost(e, mode) else { continue }
                let t = s + c + (list.count > 2 ? Self.junction(mode) : 0)
                if t < out.seconds[v] {
                    out.seconds[v] = t
                    out.previous[v] = node
                    heap.push(t, e.to)
                }
            }
        }
        if limit.isFinite || goals != nil { for i in 0..<n where !done[i] { out.seconds[i] = .infinity } }
        return out
    }

    struct Heap {
        private var items: [(Double, Int32)] = []

        mutating func push(_ s: Double, _ n: Int32) {
            items.append((s, n))
            var i = items.count - 1
            while i > 0, items[(i - 1) / 2].0 > items[i].0 {
                items.swapAt(i, (i - 1) / 2)
                i = (i - 1) / 2
            }
        }

        mutating func pop() -> (Double, Int32)? {
            guard let top = items.first else { return nil }
            let last = items.removeLast()
            if !items.isEmpty {
                items[0] = last
                var i = 0
                while true {
                    let l = 2 * i + 1, r = l + 1
                    var m = i
                    if l < items.count, items[l].0 < items[m].0 { m = l }
                    if r < items.count, items[r].0 < items[m].0 { m = r }
                    if m == i { break }
                    items.swapAt(i, m)
                    i = m
                }
            }
            return top
        }
    }
}
