import XCTest
@testable import CheerPlanKit

final class FeatureTests: XCTestCase {
    private let planner = Planner(router: Router(graph: LiegeTests.graph))

    private var race: Race {
        var r = LiegeTests.race
        r.travel = Travel(modes: [.cycle], busy: .most)
        r.spots = planner.suggest(r)
        r.session = RaceDaySession(start: r.start)
        return r
    }

    func testTheExpectedPositionOfARunner() throws {
        var r = race
        let noor = r.runners[0]
        XCTAssertNil(r.position(of: noor, at: r.start.addingTimeInterval(-10)))
        XCTAssertNil(r.position(of: noor, at: r.start.addingTimeInterval(9000)))
        XCTAssertEqual(try XCTUnwrap(r.position(of: noor, at: r.arrival(of: noor, at: 7000))), 7000, accuracy: 5)
        // After a late sighting, the position is behind the plan.
        r.session!.arrive()
        r.session!.saw(noor.id, of: r, at: r.arrival(of: noor, at: r.spots[0].metres).addingTimeInterval(300))
        XCTAssertLessThan(try XCTUnwrap(r.position(of: noor, at: r.start.addingTimeInterval(3000))), noor.planned(at: 0, length: 1) + r.course.length * 3000 / 7200 - 500)
    }

    func testATimeFromTheTrackerCorrectsThePlan() {
        var r = race
        let noor = r.runners[0], plan = r.arrival(of: noor, at: 15_000), time = r.arrival(of: noor, at: 10_000).addingTimeInterval(240)
        XCTAssertTrue(r.accepts(time, at: 10_000, for: noor, now: time))
        XCTAssertFalse(r.accepts(time, at: 10_000, for: noor, now: time.addingTimeInterval(-600)), "A time in the future")
        XCTAssertFalse(r.accepts(r.start.addingTimeInterval(600), at: 10_000, for: noor, now: time), "Faster than a world record")
        r.session!.report(noor.id, at: 10_000, time: time)
        XCTAssertGreaterThan(r.arrival(of: noor, at: 15_000).timeIntervalSince(plan), 240)
        XCTAssertEqual(r.session!.sightings(of: noor.id).count, 0)
        XCTAssertEqual(r.session!.phase, .leave)
        r.session!.undo()
        XCTAssertEqual(r.arrival(of: noor, at: 15_000), plan)
    }

    func testTheNextSpotThatIsPossible() throws {
        var r = race
        let first = r.spots[0], here = r.course.coordinate(at: first.metres)
        r.session!.arrive(at: first)
        r.session!.skip(r.spots)
        XCTAssertEqual(planner.reachable(r, from: here, at: r.arrival(of: r.runners[0], at: first.metres))?.index, 1)
        // One minute before Noor is at spot 2, only a later spot is possible.
        let late = r.firstArrival(at: r.spots[1].metres).addingTimeInterval(-60), next = try XCTUnwrap(planner.reachable(r, from: here, at: late))
        XCTAssertGreaterThan(next.index, 1)
        XCTAssertNotEqual(next.leg.status, .impossible)
        r.session!.go(to: next.index, r.spots)
        XCTAssertEqual(r.session!.phase, .travel)
        XCTAssertEqual(r.session!.results.count, next.index)
        // The trip starts at the last spot where the supporter was.
        XCTAssertLessThan(try XCTUnwrap(planner.check(r)[next.index].route?.line.first).distance(to: here), 150)
        XCTAssertNil(planner.reachable(r, from: here, at: r.start.addingTimeInterval(20_000)))
    }

    func testStayAndSeeTheRunnerAgain() throws {
        // The runners go north and come back on the other side of the same street.
        let c = try Course(points: [at(500, 0), at(500, 2000), at(520, 2000), at(520, 0)])
        var r = Race(name: "", start: Date(), course: c, runners: [Runner(name: "Noor", finishSeconds: 6000)],
                     spots: [Spot(metres: 1000, mode: .walk), Spot(metres: 2000, mode: .walk), Spot(metres: c.length, mode: .walk)])
        let p = Planner(router: Router(graph: RoadGraph(network: gridNetwork(), course: c)))
        let change = try XCTUnwrap(p.staying(at: 0, in: r))
        XCTAssertEqual(change.kind, .stay)
        XCTAssertEqual(change.spots.count, 3)
        XCTAssertEqual(change.spot.metres, 3020, accuracy: 30)
        r.spots = change.spots
        XCTAssertNil(p.staying(at: 0, in: r), "The second sighting is already in the plan")
        XCTAssertNil(p.staying(at: 2, in: r))
    }

    func testSplits() {
        var r = LiegeTests.race
        let length = r.course.length
        XCTAssertEqual(r.runners[0].planned(at: length / 2, length: length), 3600, accuracy: 0.1)
        r.runners[0].splits = [.init(metres: length / 2, seconds: 3300)]
        XCTAssertEqual(r.arrival(of: r.runners[0], at: length / 4).timeIntervalSince(r.start), 1650, accuracy: 0.1)
        XCTAssertEqual(r.arrival(of: r.runners[0], at: length).timeIntervalSince(r.start), 7200, accuracy: 0.1)
        XCTAssertGreaterThan(r.arrival(of: r.runners[0], at: length * 0.75).timeIntervalSince(r.start), 5200)
        // A split after the finish time, or in the wrong order, has no effect.
        r.runners[0].splits = [.init(metres: 5000, seconds: 9000), .init(metres: 8000, seconds: -1)]
        XCTAssertEqual(r.arrival(of: r.runners[0], at: length / 2).timeIntervalSince(r.start), 3600, accuracy: 0.1)
    }
}

final class TimingMarkTests: XCTestCase {
    func testTheMarksOfARace() {
        let marks = LiegeTests.race.course.timingMarks(.kilometres), length = LiegeTests.race.course.length
        XCTAssertEqual(marks, marks.sorted())
        XCTAssertTrue(marks.contains(5000) && marks.contains(20_000))
        XCTAssertTrue(marks.allSatisfy { $0 > 0 && $0 < length })
    }
}

final class ClosureListTests: XCTestCase {
    func testPartsOfOneStreetAreTogether() {
        var r = LiegeTests.race
        func part(_ name: String, _ metres: Double) -> Closure {
            let c = r.course.coordinate(at: metres)
            var closure = Closure(name: name, lines: [[c, c]])
            closure.official = .init(id: "\(metres)", authority: "Gemeente", reason: .roadworks, from: r.start, until: nil, bothWays: true, reopened: nil)
            return closure
        }
        r.closures = [part("Dam", 1000), part("Dam", 1200), part("", 2000), part("", 2100), Closure(name: "Own", lines: [])]
        XCTAssertEqual(r.officialClosures.map(\.count).sorted(), [1, 1, 2])
        XCTAssertEqual(r.closedCount, 4)
        r.closures[0].official?.reopened = true
        r.closures[1].official?.reopened = true
        XCTAssertEqual(r.closedCount, 3)
    }
}
