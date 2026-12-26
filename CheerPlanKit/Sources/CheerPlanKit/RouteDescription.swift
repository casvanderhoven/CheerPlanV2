import Foundation

/// Changes a list of nodes into a route with clear instructions.
extension Router {
    private struct Leg {
        var road: String
        var generic: Bool
        var from: Int
        var to: Int
    }

    private static func words(for kind: RoadKind) -> String {
        switch kind {
        case .footway: "the footpath"
        case .path: "the path"
        case .cycleway: "the cycle path"
        case .track: "the track"
        case .steps: "the steps"
        case .service: "the service road"
        case .main, .street: "the road"
        }
    }

    func describe(_ nodes: [Int], origin: Coordinate, target: Coordinate, mode: TravelMode, seconds: Double,
                  parkAt: Int?) -> Route {
        let line = nodes.map(graph.network.coordinate)
        guard line.count > 1 else {
            var r = Route.estimate(from: origin, to: target, mode: mode)
            r.isEstimate = false
            r.movingSeconds = seconds
            return r
        }
        var total = [0.0]
        for (a, b) in zip(line, line.dropFirst()) { total.append(total[total.count - 1] + a.distance(to: b)) }
        let used = zip(nodes, nodes.dropFirst()).map { a, b in graph.edges(of: a).first { Int($0.to) == b } }
        var route = Route(mode: mode, line: line, cumulative: total, movingSeconds: seconds, steps: [], crossings: [],
                          parking: parkAt.map { line[$0] }, side: nil, isEstimate: false)
        route.steps = steps(route, nodes, used, parkAt)
        route.crossings = crossings(route, used)
        let near = route.coordinate(at: route.length - 30), m = graph.course.nearest(to: target)
        let side = graph.course.side(of: near, near: graph.course.nearest(to: near).metres)
        if m.offset < 60, abs(side) > 6 { route.side = side }
        return route
    }

    private func steps(_ route: Route, _ nodes: [Int], _ used: [RoadGraph.Edge?], _ parkAt: Int?) -> [RouteStep] {
        let total = route.cumulative
        var legs: [Leg] = []
        for (i, e) in used.enumerated() {
            let way = e.map { graph.network.ways[Int($0.way)] }
            let name = way.map { graph.network.names[Int($0.name)] } ?? ""
            let road = name.isEmpty ? Self.words(for: way?.kind ?? .path) : name
            if let last = legs.last, i != parkAt, last.road == road || total[i + 1] - total[i] < 0.5 {
                legs[legs.count - 1].to = i + 1
            } else {
                legs.append(Leg(road: road, generic: name.isEmpty, from: i, to: i + 1))
            }
        }
        // A very short piece between two roads is not a separate instruction.
        var clean: [Leg] = []
        for leg in legs {
            if let last = clean.last, leg.from != parkAt, total[leg.to] - total[leg.from] < 25 || last.road == leg.road {
                clean[clean.count - 1].to = leg.to
            } else {
                clean.append(leg)
            }
        }
        func turn(_ i: Int) -> Double {
            let at = total[i], here = route.line[i]
            return Geometry.turn(from: route.coordinate(at: max(0, at - 18)).bearing(to: here),
                                 to: here.bearing(to: route.coordinate(at: min(route.length, at + 18))))
        }
        var out: [RouteStep] = []
        func add(_ kind: RouteStep.Kind, _ i: Int, _ angle: Double, _ road: String) {
            out.append(RouteStep(kind: kind, angle: angle, road: road, at: total[i], coordinate: route.line[i]))
        }
        for (n, leg) in clean.enumerated() {
            if n == 0 { add(.depart, leg.from, 0, leg.road) } else if leg.from == parkAt { add(.park, leg.from, 0, leg.road) } else {
                let a = turn(leg.from)
                // On a road that only changes its name, a message is useful for a long part.
                if abs(a) >= 25 || !leg.generic && total[leg.to] - total[leg.from] > 400 { add(.turn, leg.from, a, leg.road) }
            }
            for i in (leg.from + 1)..<max(leg.from + 1, leg.to) where graph.edges(of: nodes[i]).count > 2 {
                let a = turn(i)
                if abs(a) > 55, total[i] - (out.last?.at ?? 0) > 35 { add(.turn, i, a, leg.road) }
            }
        }
        out.append(RouteStep(kind: .arrive, angle: 0, road: "", at: route.length, coordinate: route.line[route.line.count - 1]))
        return out
    }

    /// The places where the route goes from one side of the course to the other side.
    private func crossings(_ route: Route, _ used: [RoadGraph.Edge?]) -> [CourseCrossing] {
        let close = used.contains { ($0?.flags ?? 0) & (RoadGraph.Mark.onCourse | RoadGraph.Mark.crossesCourse) != 0 }
        guard close else { return [] }
        var out: [CourseCrossing] = [], last: (side: Double, at: Double, metres: Double)?
        var at = 0.0
        while at <= route.length {
            let c = route.coordinate(at: at), n = graph.course.nearest(to: c)
            if n.offset > 13, n.offset < 150 {
                let s = graph.course.side(of: c, near: n.metres) > 0 ? 1.0 : -1
                if let l = last, l.side != s, at - l.at < 250, abs(l.metres - n.metres) < 400 {
                    let mid = (l.at + at) / 2, i = min(used.count - 1, max(0, (route.cumulative.firstIndex { $0 > mid } ?? 1) - 1))
                    let way = used[i].map { graph.network.ways[Int($0.way)] }
                    // A bridge or a tunnel is not a crossing between the runners.
                    if (way?.flags ?? 0) & RoadNetwork.Flag.bridgeOrTunnel == 0 {
                        out.append(CourseCrossing(at: mid, coordinate: route.coordinate(at: mid), road: way.map { graph.network.names[Int($0.name)] } ?? ""))
                    }
                }
                last = (s, at, n.metres)
            }
            at += 8
        }
        return out
    }
}
