import Foundation

/// A new or moved spot, with its effect on the plan. The supporter sees it before the plan changes.
public struct PlanChange: Sendable {
    public enum Kind: Sendable, Equatable { case add, move }
    public let kind: Kind
    /// The complete plan after the change.
    public let spots: [Spot]
    /// The position of the changed spot in `spots`.
    public let index: Int
    public let legs: [LegCheck]

    public var spot: Spot { spots[index] }
    public var trip: LegCheck { legs[index] }
    public var next: LegCheck? { legs.indices.contains(index + 1) ? legs[index + 1] : nil }
    /// False when this change makes a trip impossible.
    public var works: Bool { trip.status != .impossible && next?.status != .impossible }

    /// The new spot uses the travel mode of the spot after it, or of the last spot.
    public static func add(_ metres: Double, to race: Race) -> (spots: [Spot], index: Int) {
        var spots = race.spots
        let i = spots.firstIndex { $0.metres > metres } ?? spots.count
        let mode = spots.indices.contains(i) ? spots[i].mode : spots.last?.mode ?? .walk
        spots.insert(Spot(metres: metres, mode: mode), at: i)
        return (spots, i)
    }

    /// The distances to which a spot can move. It stays between its neighbours, so the order of the day does not change.
    public static func room(for i: Int, in race: Race) -> ClosedRange<Double> {
        let low = i > 0 ? race.spots[i - 1].metres + 300 : 0
        let high = i + 1 < race.spots.count ? race.spots[i + 1].metres - 300 : race.course.length
        return low...max(low, high)
    }
}

extension Planner {
    public func adding(_ metres: Double, to race: Race) -> PlanChange {
        let new = PlanChange.add(metres, to: race)
        return PlanChange(kind: .add, spots: new.spots, index: new.index, legs: check(race, spots: new.spots))
    }

    public func moving(_ i: Int, to metres: Double, in race: Race) -> PlanChange? {
        guard race.spots.indices.contains(i) else { return nil }
        var spots = race.spots
        let room = PlanChange.room(for: i, in: race)
        spots[i].metres = min(room.upperBound, max(room.lowerBound, metres))
        return PlanChange(kind: .move, spots: spots, index: i, legs: check(race, spots: spots))
    }
}

extension Course {
    /// The place on the course closest to a finger, within a part of the course. A second pass of the same street must not catch the spot.
    public func nearest(to c: Coordinate, in part: ClosedRange<Double>) -> Pass {
        let plane = LocalPlane(origin: c), p = Vec(x: 0, y: 0), line = slice(from: part.lowerBound, to: part.upperBound)
        var best = Pass(metres: part.lowerBound, offset: .infinity), at = part.lowerBound
        for (a, b) in zip(line, line.dropFirst()) {
            let d = a.distance(to: b), near = Geometry.nearest(on: plane.point(a), plane.point(b), to: p)
            if near.distance < best.offset { best = Pass(metres: min(part.upperBound, at + near.t * d), offset: near.distance) }
            at += d
        }
        return best
    }
}
