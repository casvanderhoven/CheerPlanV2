import Foundation

/// The street network, ready for route searches. It knows the course and all closed roads.
public final class RoadGraph: Sendable {
    struct Edge {
        var to: Int32
        var way: Int32
        var length: Float
        var flags: UInt8
    }

    enum Mark {
        static let onCourse: UInt8 = 1
        static let crossesCourse: UInt8 = 2
        static let closed: UInt8 = 4
        static let closedForCars: UInt8 = 8
        static let backwards: UInt8 = 16
        static let closedForBicycles: UInt8 = 32
    }

    public let network: RoadNetwork
    public let course: Course
    public let rules: CourseRules
    let plane: LocalPlane
    let position: [Vec]
    let first: [Int32]
    let edges: [Edge]
    /// For each travel mode: the nodes that connect to the main street network.
    private let connected: [TravelMode: [Bool]]
    private let cells: [Cell: [Int32]]
    /// A car cannot park on the course or directly next to it.
    let canPark: [Bool]
    /// The street nodes at the entrance of a car park, with its name.
    let carParks: [Int32: String]

    struct Cell: Hashable {
        let x: Int32, y: Int32
        init(_ v: Vec, size: Double) {
            x = Int32((v.x / size).rounded(.down))
            y = Int32((v.y / size).rounded(.down))
        }
        init(x: Int32, y: Int32) { self.x = x; self.y = y }
    }

    /// Finds line segments that are close to a place.
    struct SegmentIndex {
        private var cells: [Cell: [Int32]] = [:]
        private(set) var segments: [(a: Vec, b: Vec)] = []

        mutating func add(_ line: [Vec], reach: Double) {
            for (a, b) in zip(line, line.dropFirst()) {
                let id = Int32(segments.count)
                segments.append((a, b))
                let lo = Cell(Vec(x: min(a.x, b.x) - reach, y: min(a.y, b.y) - reach), size: 60)
                let hi = Cell(Vec(x: max(a.x, b.x) + reach, y: max(a.y, b.y) + reach), size: 60)
                for x in lo.x...hi.x { for y in lo.y...hi.y { cells[Cell(x: x, y: y), default: []].append(id) } }
            }
        }

        func near(_ p: Vec) -> [Int32] { cells[Cell(p, size: 60)] ?? [] }

        func near(from a: Vec, to b: Vec) -> Set<Int32> {
            let lo = Cell(Vec(x: min(a.x, b.x), y: min(a.y, b.y)), size: 60)
            let hi = Cell(Vec(x: max(a.x, b.x), y: max(a.y, b.y)), size: 60)
            var out = Set<Int32>()
            for x in lo.x...hi.x { for y in lo.y...hi.y { out.formUnion(cells[Cell(x: x, y: y)] ?? []) } }
            return out
        }

        func runsAlong(_ a: Vec, _ b: Vec, reach: Double) -> Bool {
            let mid = (a + b) * 0.5
            return near(mid).contains { i in
                let s = segments[Int(i)]
                return Geometry.nearest(on: s.a, s.b, to: mid).distance <= reach && Geometry.lineAngle(b - a, s.b - s.a) < 28
            }
        }

        func intersects(_ a: Vec, _ b: Vec) -> Bool {
            near(from: a, to: b).contains { i in
                let s = segments[Int(i)]
                return Geometry.intersection(a, b, s.a, s.b) != nil
            }
        }
    }

    public init(network: RoadNetwork, course: Course, closures: [Closure] = [], rules: CourseRules = CourseRules()) {
        self.network = network
        self.course = course
        self.rules = rules
        let plane = LocalPlane(origin: course.points[course.points.count / 2])
        self.plane = plane
        let position = (0..<network.lat.count).map { plane.point(network.coordinate($0)) }
        self.position = position

        var courseIndex = SegmentIndex(), closed = SegmentIndex(), closedForCars = SegmentIndex()
        courseIndex.add(course.points.map(plane.point), reach: 14)
        var official = SegmentIndex(), rule: [(cars: Bool, bicycles: Bool, bothWays: Bool)] = []
        for c in closures where !c.isOpen {
            if let o = c.official {
                for line in c.lines {
                    official.add(line.map(plane.point), reach: Self.officialReach)
                    while rule.count < official.segments.count { rule.append((c.closes(.drive), c.closes(.cycle), o.bothWays)) }
                }
                continue
            }
            for line in c.lines {
                if c.scope == .everyone { closed.add(line.map(plane.point), reach: 9) } else { closedForCars.add(line.map(plane.point), reach: 9) }
            }
        }

        let closedCourse = rules.closedForCars
        canPark = position.map { p in
            !closedCourse || !courseIndex.near(p).contains { i in
                let s = courseIndex.segments[Int(i)]
                return Geometry.nearest(on: s.a, s.b, to: p).distance < 14
            }
        }

        var list: [(from: Int32, edge: Edge)] = []
        var degree = [Int32](repeating: 0, count: position.count + 1)
        for (w, way) in network.ways.enumerated() {
            let over = way.flags & RoadNetwork.Flag.bridgeOrTunnel != 0
            for (m, n) in zip(way.nodes, way.nodes.dropFirst()) where m != n {
                let a = position[Int(m)], b = position[Int(n)]
                var f: UInt8 = 0
                if courseIndex.runsAlong(a, b, reach: 12) { f |= Mark.onCourse }
                else if !over, courseIndex.intersects(a, b) { f |= Mark.crossesCourse }
                if closed.runsAlong(a, b, reach: 7) { f |= Mark.closed }
                if closedForCars.runsAlong(a, b, reach: 7) { f |= Mark.closedForCars }
                let d = Float((b - a).length)
                let shut = rule.isEmpty ? (0, 0) : Self.officialMarks(from: a, to: b, way: way, official, rule)
                list.append((m, Edge(to: n, way: Int32(w), length: d, flags: f | shut.0)))
                list.append((n, Edge(to: m, way: Int32(w), length: d, flags: f | shut.1 | Mark.backwards)))
                degree[Int(m) + 1] += 1
                degree[Int(n) + 1] += 1
            }
        }
        for i in 1..<degree.count { degree[i] += degree[i - 1] }
        first = degree
        var at = degree
        var edges = [Edge](repeating: Edge(to: 0, way: 0, length: 0, flags: 0), count: list.count)
        for item in list {
            edges[Int(at[Int(item.from)])] = item.edge
            at[Int(item.from)] += 1
        }
        self.edges = edges

        var connected: [TravelMode: [Bool]] = [:]
        for mode in TravelMode.onStreets {
            connected[mode] = Self.mainPart(first: degree, edges: edges, ways: network.ways, mode: mode)
        }
        self.connected = connected
        var cells: [Cell: [Int32]] = [:]
        for (i, p) in position.enumerated() where degree[i + 1] > degree[i] { cells[Cell(p, size: 100), default: []].append(Int32(i)) }
        self.cells = cells

        // A car park connects to the closest street for cars.
        var parks: [Int32: String] = [:]
        for park in network.carParks ?? [] {
            let p = plane.point(park.coordinate), mid = Cell(p, size: 100)
            var best = 150.0, node: Int32?
            for x in Int32(-2)...2 { for y in Int32(-2)...2 {
                for i in cells[Cell(x: mid.x + x, y: mid.y + y)] ?? [] where canPark[Int(i)] && connected[.drive]?[Int(i)] == true {
                    let d = (position[Int(i)] - p).length
                    if d < best { (best, node) = (d, i) }
                }
            } }
            if let node, (parks[node] ?? "").isEmpty { parks[node] = park.name }
        }
        carParks = parks
    }

    static let officialReach = 12.0

    /// The line of a road authority comes from another map, so it can be some metres away and end in the middle of a street.
    /// A street is closed when at least 15 metres, or half of it, lies along such a line. The result has the marks for both directions.
    private static func officialMarks(from a: Vec, to b: Vec, way: RoadNetwork.Way, _ index: SegmentIndex,
                                      _ rule: [(cars: Bool, bicycles: Bool, bothWays: Bool)]) -> (UInt8, UInt8) {
        // A supporter can walk with the bicycle on a footpath next to the closed road.
        let cars = speed(way, .drive) != nil, bicycles = way.kind != .footway && way.kind != .path && way.kind != .steps
        let d = b - a, count = max(1, Int((d.length / 5).rounded()))
        guard cars || bicycles else { return (0, 0) }
        var hits = [0, 0, 0, 0]
        for k in 0..<count {
            let p = a + d * ((Double(k) + 0.5) / Double(count))
            var hit = [false, false, false, false]
            for i in index.near(p) {
                let s = index.segments[Int(i)], n = Geometry.nearest(on: s.a, s.b, to: p), along = s.b - s.a
                guard n.distance <= officialReach, n.t > 0, n.t < 1, Geometry.lineAngle(d, along) < 25 else { continue }
                let same = d.x * along.x + d.y * along.y > 0, r = rule[Int(i)]
                if cars, r.cars { hit[same ? 0 : 1] = true; if r.bothWays { hit[same ? 1 : 0] = true } }
                if bicycles, r.bicycles { hit[same ? 2 : 3] = true; if r.bothWays { hit[same ? 3 : 2] = true } }
            }
            for j in 0..<4 where hit[j] { hits[j] += 1 }
        }
        let closed = hits.map { $0 >= 3 || $0 * 2 >= count && $0 > 0 }
        return ((closed[0] ? Mark.closedForCars : 0) | (closed[2] ? Mark.closedForBicycles : 0),
                (closed[1] ? Mark.closedForCars : 0) | (closed[3] ? Mark.closedForBicycles : 0))
    }

    private static func mainPart(first: [Int32], edges: [Edge], ways: [RoadNetwork.Way], mode: TravelMode) -> [Bool] {
        let n = first.count - 1
        var group = [Int32](repeating: -1, count: n), best: (id: Int32, size: Int) = (-1, 0), next: Int32 = 0
        for s in 0..<n where group[s] < 0 {
            var stack = [s], size = 0
            group[s] = next
            while let u = stack.popLast() {
                size += 1
                for e in edges[Int(first[u])..<Int(first[u + 1])] where group[Int(e.to)] < 0 && speed(ways[Int(e.way)], mode) != nil {
                    group[Int(e.to)] = next
                    stack.append(Int(e.to))
                }
            }
            if size > best.size { best = (next, size) }
            next += 1
        }
        return group.map { $0 == best.id }
    }

    /// Metres per second, or nil when the road does not allow this travel mode.
    static func speed(_ way: RoadNetwork.Way, _ mode: TravelMode) -> Double? {
        switch mode {
        case .walk:
            if way.flags & RoadNetwork.Flag.noFoot != 0 { return nil }
            return way.kind == .steps ? 0.8 : 1.3
        case .cycle:
            if way.flags & RoadNetwork.Flag.noBicycle != 0 {
                // It is always possible to push a bicycle on a footpath.
                return way.flags & RoadNetwork.Flag.noFoot == 0 && way.kind != .steps ? 1.2 : nil
            }
            switch way.kind {
            case .steps: return nil
            case .footway: return 1.6
            case .path: return 2.8
            case .track: return 3.2
            case .cycleway: return 4.5
            case .main: return 4.0
            default: return 4.2
            }
        case .drive:
            if way.flags & RoadNetwork.Flag.noCar != 0 { return nil }
            switch way.kind {
            case .motorway: return 25
            case .main: return 10
            case .street: return 7
            case .service: return 3
            default: return nil
            }
        case .transit: return nil
        }
    }

    /// Seconds to use an edge, or nil when it is not possible.
    func cost(_ e: Edge, _ mode: TravelMode) -> Double? {
        let way = network.ways[Int(e.way)]
        guard e.flags & Mark.closed == 0, var v = Self.speed(way, mode) else { return nil }
        if mode != .drive { v *= rules.pace }
        let back = e.flags & Mark.backwards != 0
        let course = e.flags & (Mark.onCourse | Mark.crossesCourse) != 0
        switch mode {
        case .drive:
            if e.flags & Mark.closedForCars != 0 || back && way.flags & RoadNetwork.Flag.oneWay != 0 { return nil }
            if course && rules.closedForCars { return nil }
        case .cycle:
            if e.flags & Mark.closedForBicycles != 0 || back && way.flags & RoadNetwork.Flag.oneWayForBicycles != 0 { return nil }
            // Supporters must not cycle between the runners.
            if e.flags & Mark.onCourse != 0 { v = min(v, 1.2) }
        case .walk, .transit: break
        }
        if course && mode != .drive && !rules.canCross { return nil }
        return Double(e.length) / v + (e.flags & Mark.crossesCourse != 0 && mode != .drive ? Router.crossingSeconds : 0)
    }

    func edges(of node: Int) -> ArraySlice<Edge> { edges[Int(first[node])..<Int(first[node + 1])] }

    /// The nodes from which a route in this mode can start, close to a place.
    func entries(near c: Coordinate, mode: TravelMode, reach: Double = 700) -> [(node: Int, distance: Double)] {
        let p = plane.point(c)
        guard let ok = connected[mode] else { return [] }
        var found: [(node: Int, distance: Double)] = [], ring: Int32 = 0
        let mid = Cell(p, size: 100), last = Int32((reach / 100).rounded(.up))
        while ring <= last {
            for x in -ring...ring { for y in -ring...ring where max(abs(x), abs(y)) == ring {
                for i in cells[Cell(x: mid.x + x, y: mid.y + y)] ?? [] where ok[Int(i)] {
                    guard edges(of: Int(i)).contains(where: { cost($0, mode) != nil }) else { continue }
                    let d = (position[Int(i)] - p).length
                    if d <= reach { found.append((Int(i), d)) }
                }
            } }
            if let best = found.map(\.distance).min(), best < Double(ring) * 100 { break }
            ring += 1
        }
        guard let best = found.map(\.distance).min() else { return [] }
        return found.filter { $0.distance <= best + 25 }
    }

    // MARK: Closed roads

    public struct Road: Sendable {
        public let name: String
        public let line: [Coordinate]
    }

    /// The part of a road between two junctions, close to a tap on the map.
    public func road(near c: Coordinate, within reach: Double = 60) -> Road? {
        let p = plane.point(c), mid = Cell(p, size: 100)
        var best: (from: Int, edge: Edge, distance: Double)?
        for x in Int32(-2)...2 { for y in Int32(-2)...2 {
            for i in cells[Cell(x: mid.x + x, y: mid.y + y)] ?? [] {
                for e in edges(of: Int(i)) {
                    let d = Geometry.nearest(on: position[Int(i)], position[Int(e.to)], to: p).distance
                    if d < best?.distance ?? reach { best = (Int(i), e, d) }
                }
            }
        } }
        guard let best else { return nil }
        let way = best.edge.way
        func extend(_ start: Int, from: Int) -> [Int] {
            var out: [Int] = [], prev = from, now = start
            while out.count < 500 {
                out.append(now)
                let next = edges(of: now).filter { Int($0.to) != prev }
                guard next.count == 1, next[next.startIndex].way == way, Int(next[next.startIndex].to) != from else { break }
                prev = now
                now = Int(next[next.startIndex].to)
            }
            return out
        }
        let a = best.from, b = Int(best.edge.to)
        let nodes = extend(a, from: b).reversed() + extend(b, from: a)
        let w = network.ways[Int(way)]
        return Road(name: network.names[Int(w.name)], line: nodes.map(network.coordinate))
    }

    public var streetNames: [String] {
        let used = Set(network.ways.map(\.name))
        return used.map { network.names[Int($0)] }.filter { !$0.isEmpty }.sorted()
    }

    public func lines(named name: String) -> [[Coordinate]] {
        guard let n = network.names.firstIndex(of: name) else { return [] }
        return network.ways.filter { $0.name == Int32(n) }.map { $0.nodes.map { network.coordinate(Int($0)) } }
    }
}

extension RoadGraph {
    /// The closest street that has a name.
    public func streetName(near c: Coordinate, within reach: Double = 150) -> String? {
        let p = plane.point(c)
        var best = reach, name: String?
        for w in network.ways where w.name != 0 {
            for (m, n) in zip(w.nodes, w.nodes.dropFirst()) {
                let a = position[Int(m)], b = position[Int(n)]
                if min(abs(a.x - p.x), abs(b.x - p.x)) > 500 || min(abs(a.y - p.y), abs(b.y - p.y)) > 500 { continue }
                let d = Geometry.nearest(on: a, b, to: p).distance
                if d < best {
                    best = d
                    name = network.names[Int(w.name)]
                }
            }
        }
        return name
    }
}
