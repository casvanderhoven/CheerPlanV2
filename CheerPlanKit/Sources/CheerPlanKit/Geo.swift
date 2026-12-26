import Foundation

public struct Coordinate: Codable, Hashable, Sendable {
    public var lat: Double
    public var lon: Double

    public init(lat: Double, lon: Double) {
        self.lat = lat
        self.lon = lon
    }

    public func distance(to other: Coordinate) -> Double {
        let r = 6_371_000.0
        let p1 = lat * .pi / 180, p2 = other.lat * .pi / 180
        let dp = p2 - p1, dl = (other.lon - lon) * .pi / 180
        let a = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * r * atan2(sqrt(a), sqrt(max(0, 1 - a)))
    }

    /// Compass direction in degrees, 0 is north and 90 is east.
    public func bearing(to other: Coordinate) -> Double {
        let dx = (other.lon - lon) * cos((lat + other.lat) / 2 * .pi / 180)
        let dy = other.lat - lat
        let d = atan2(dx, dy) * 180 / .pi
        return d < 0 ? d + 360 : d
    }
}

/// A flat metre grid around one point. It is accurate enough for the area of one race.
public struct LocalPlane: Sendable {
    public let origin: Coordinate
    let kx: Double
    let ky = 111_194.9

    public init(origin: Coordinate) {
        self.origin = origin
        kx = 111_194.9 * cos(origin.lat * .pi / 180)
    }

    public func point(_ c: Coordinate) -> Vec {
        Vec(x: (c.lon - origin.lon) * kx, y: (c.lat - origin.lat) * ky)
    }

    public func coordinate(_ v: Vec) -> Coordinate {
        Coordinate(lat: origin.lat + v.y / ky, lon: origin.lon + v.x / kx)
    }
}

public struct Vec: Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    static func - (a: Vec, b: Vec) -> Vec { Vec(x: a.x - b.x, y: a.y - b.y) }
    static func + (a: Vec, b: Vec) -> Vec { Vec(x: a.x + b.x, y: a.y + b.y) }
    static func * (a: Vec, k: Double) -> Vec { Vec(x: a.x * k, y: a.y * k) }
    func dot(_ b: Vec) -> Double { x * b.x + y * b.y }
    func cross(_ b: Vec) -> Double { x * b.y - y * b.x }
    var length: Double { (x * x + y * y).squareRoot() }
}

enum Geometry {
    /// The nearest place on the segment a-b: its share of the segment (0...1) and the distance.
    static func nearest(on a: Vec, _ b: Vec, to p: Vec) -> (t: Double, distance: Double) {
        let d = b - a, l2 = d.dot(d)
        let t = l2 == 0 ? 0 : min(1, max(0, (p - a).dot(d) / l2))
        return (t, (p - (a + d * t)).length)
    }

    static func intersection(_ a: Vec, _ b: Vec, _ c: Vec, _ d: Vec) -> Vec? {
        let r = b - a, s = d - c, den = r.cross(s)
        if abs(den) < 1e-9 { return nil }
        let t = (c - a).cross(s) / den, u = (c - a).cross(r) / den
        return t >= 0 && t <= 1 && u >= 0 && u <= 1 ? a + r * t : nil
    }

    /// Turn from one compass direction to another: -180...180, positive is right.
    static func turn(from a: Double, to b: Double) -> Double {
        var d = (b - a).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }

    /// The angle between two lines without a direction: 0...90.
    static func lineAngle(_ a: Vec, _ b: Vec) -> Double {
        let l = a.length * b.length
        return l == 0 ? 0 : acos(min(1, abs(a.dot(b)) / l)) * 180 / .pi
    }
}
