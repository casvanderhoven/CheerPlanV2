import Foundation

public struct Course: Codable, Hashable, Sendable {
    public let points: [Coordinate]
    /// Distance from the start for each point, in metres.
    public let cumulative: [Double]

    public var length: Double { cumulative.last ?? 0 }

    public enum Failure: Error, Equatable { case tooShort }

    public init(points raw: [Coordinate]) throws {
        var kept: [Coordinate] = [], total: [Double] = []
        for p in raw where (-90...90).contains(p.lat) && (-180...180).contains(p.lon) {
            guard let last = kept.last else {
                kept.append(p)
                total.append(0)
                continue
            }
            let d = last.distance(to: p)
            if d < 1 { continue }
            kept.append(p)
            total.append(total[total.count - 1] + d)
        }
        guard kept.count > 1, (total.last ?? 0) >= 200 else { throw Failure.tooShort }
        points = kept
        cumulative = total
    }

    private func segment(at metres: Double) -> (index: Int, t: Double) {
        let m = min(max(0, metres), length)
        var lo = 0, hi = cumulative.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if cumulative[mid] <= m { lo = mid } else { hi = mid }
        }
        let span = cumulative[lo + 1] - cumulative[lo]
        return (lo, span == 0 ? 0 : (m - cumulative[lo]) / span)
    }

    public func coordinate(at metres: Double) -> Coordinate {
        let (i, t) = segment(at: metres), a = points[i], b = points[i + 1]
        return Coordinate(lat: a.lat + (b.lat - a.lat) * t, lon: a.lon + (b.lon - a.lon) * t)
    }

    /// The compass direction in which the runners move at this distance.
    public func bearing(at metres: Double) -> Double {
        coordinate(at: max(0, metres - 15)).bearing(to: coordinate(at: min(length, metres + 15)))
    }

    /// The part of the course between two distances.
    public func slice(from a: Double, to b: Double) -> [Coordinate] {
        guard b > a else { return [] }
        let inner = zip(points, cumulative).filter { $0.1 > a && $0.1 < b }.map(\.0)
        return [coordinate(at: a)] + inner + [coordinate(at: b)]
    }

    public struct Pass: Hashable, Sendable {
        public let metres: Double
        public let offset: Double
    }

    /// Each time that the course passes close to a place. A loop or a lap gives more than one pass.
    public func passes(near c: Coordinate, within reach: Double) -> [Pass] {
        let plane = LocalPlane(origin: c), p = Vec(x: 0, y: 0)
        var all: [Pass] = []
        for i in 0..<(points.count - 1) {
            let near = Geometry.nearest(on: plane.point(points[i]), plane.point(points[i + 1]), to: p)
            if near.distance <= reach {
                all.append(Pass(metres: cumulative[i] + near.t * (cumulative[i + 1] - cumulative[i]), offset: near.distance))
            }
        }
        // Points that belong to one pass are close together along the course.
        var out: [Pass] = []
        for pass in all {
            if let last = out.last, pass.metres - last.metres < max(300, reach * 3) {
                if pass.offset < last.offset { out[out.count - 1] = pass }
            } else {
                out.append(pass)
            }
        }
        return out
    }

    public func nearest(to c: Coordinate) -> Pass {
        let plane = LocalPlane(origin: c), p = Vec(x: 0, y: 0)
        var best = Pass(metres: 0, offset: .infinity)
        for i in 0..<(points.count - 1) {
            let near = Geometry.nearest(on: plane.point(points[i]), plane.point(points[i + 1]), to: p)
            if near.distance < best.offset {
                best = Pass(metres: cumulative[i] + near.t * (cumulative[i + 1] - cumulative[i]), offset: near.distance)
            }
        }
        return best
    }

    /// Positive when the place is on the right side of the runners.
    public func side(of c: Coordinate, near metres: Double) -> Double {
        let plane = LocalPlane(origin: c)
        let a = plane.point(coordinate(at: max(0, metres - 20))), b = plane.point(coordinate(at: min(length, metres + 20)))
        let d = b - a
        return d.length == 0 ? 0 : -d.cross(Vec(x: 0, y: 0) - a) / d.length
    }
}
