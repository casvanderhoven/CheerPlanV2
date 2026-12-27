import XCTest
@testable import CheerPlanKit

/// The cases that gave a wrong answer on race day in build 3.
final class RaceDayCorrectTests: XCTestCase {
    private let race = LiegeTests.race
    private let planner = Planner(router: Router(graph: LiegeTests.graph))

    private var twoRunners: Race {
        var r = race
        r.runners.append(Runner(name: "Sam", finishSeconds: 9000))
        r.spots = [Spot(metres: 5000, mode: .cycle), Spot(metres: 12_000, mode: .cycle), Spot(metres: r.course.length, mode: .cycle)]
        r.session = RaceDaySession(start: r.start)
        return r
    }

    func testAStartPlaceOutsideTheStreetsGivesNoTimeToLeave() {
        var r = race
        r.home = Place(name: "Far away", coordinate: Coordinate(lat: 50.85, lon: 5.69))
        r.spots = [Spot(metres: 5000, mode: .cycle)]
        XCTAssertFalse(LiegeTests.network.covers(r.home!.coordinate))
        XCTAssertTrue(LiegeTests.network.covers(race.home!.coordinate))
        let leg = planner.check(r)[0]
        XCTAssertNil(leg.route)
        XCTAssertFalse(leg.leaveIsKnown)
        XCTAssertEqual(leg.words, "No open route")
        r.session = RaceDaySession(start: r.start)
        XCTAssertEqual(r.alerts([leg], after: r.start.addingTimeInterval(-9000), unit: .kilometres) { _ in "" }.map(\.id), ["look-0"])
        // Without a start place, there is no trip and thus no problem.
        r.home = nil
        XCTAssertEqual(planner.check(r)[0].status, .comfortable)
    }

    func testTheCarTimeHasDriveParkingAndWalk() throws {
        let c = race.course
        let r = try XCTUnwrap(planner.router?.route(from: c.coordinate(at: 2000), to: c.coordinate(at: c.length), mode: .drive))
        let park = try XCTUnwrap(r.parkAt)
        XCTAssertEqual(r.clock.count, r.line.count)
        XCTAssertEqual(r.clock.last ?? 0, r.movingSeconds, accuracy: 0.5)
        XCTAssertEqual(r.remainingSeconds(from: 0), r.seconds, accuracy: 1)
        let walk = r.length - park
        XCTAssertGreaterThan(walk, 100)
        XCTAssertGreaterThan(r.remainingSeconds(from: park + 1), walk / 1.45)
        XCTAssertEqual(r.remainingSeconds(from: park - 1) - r.remainingSeconds(from: park + 1), 300, accuracy: 5)
        XCTAssertEqual(r.mode(at: park + 1), .walk)
        XCTAssertEqual(r.mode(at: park - 1), .drive)
        // Practice stands still while the supporter parks.
        let arrive = r.moving(at: park)
        XCTAssertEqual(r.metres(after: arrive + 10), park, accuracy: 2)
        XCTAssertEqual(r.metres(after: arrive + 290), park, accuracy: 2)
        XCTAssertGreaterThan(r.metres(after: arrive + 360), park + 30)
        XCTAssertEqual(r.metres(after: r.seconds + 1), r.length, accuracy: 1)
    }

    func testACarParkIsBetterThanAStreet() throws {
        var net = LiegeTests.network
        let c = race.course, from = c.coordinate(at: 2000), to = c.coordinate(at: 15_000)
        let street = try XCTUnwrap(planner.router?.route(from: from, to: to, mode: .drive))
        XCTAssertEqual(street.steps.first { $0.kind == .park }?.action, "Look for a place to park, then walk")
        net.carParks = [.init(coordinate: try XCTUnwrap(street.parking), name: "P1")]
        let r = try XCTUnwrap(Router(graph: RoadGraph(network: net, course: c)).route(from: from, to: to, mode: .drive))
        XCTAssertEqual(r.steps.first { $0.kind == .park }?.action, "Park at P1, then walk")
    }

    func testTheWalkToTheCarIsPartOfTheTrip() throws {
        let c = race.course, car = c.coordinate(at: c.length)
        let first = try XCTUnwrap(planner.router?.route(from: c.coordinate(at: 1000), to: car, mode: .drive))
        let r = try XCTUnwrap(planner.router?.route(from: car, to: c.coordinate(at: 15_000), mode: .drive, car: first.parking))
        let at = try XCTUnwrap(r.carAt)
        XCTAssertEqual(r.mode(at: 0), .walk)
        XCTAssertEqual(r.mode(at: at + 1), .drive)
        XCTAssertEqual(r.steps.first { $0.kind == .car }?.at ?? 0, at, accuracy: 0.1)
    }

    func testTheRealParkingPlaceReplacesThePlan() throws {
        var r = race
        r.spots = [Spot(metres: 5000, mode: .drive), Spot(metres: 15_000, mode: .drive)]
        r.session = RaceDaySession(start: r.start)
        let plan = planner.check(r)[1]
        let real = try XCTUnwrap(planner.router?.route(from: r.home!.coordinate, to: r.course.coordinate(at: 6000), mode: .drive)?.parking)
        r.session!.depart()
        r.session!.arrive(car: real)
        r.session!.saw(r.spots, at: r.firstArrival(at: 5000))
        XCTAssertNotEqual(planner.check(r)[1].route?.line, plan.route?.line)
    }

    func testEachRunnerCorrectsTheirOwnTimes() {
        var r = twoRunners
        let noor = r.runners[0], sam = r.runners[1]
        let plan = [noor, sam].map { r.arrival(of: $0, at: 12_000) }
        r.session!.arrive()
        r.session!.saw(noor.id, of: r, at: r.arrival(of: noor, at: 5000).addingTimeInterval(300))
        XCTAssertEqual(r.session!.phase, .wait)
        XCTAssertEqual(r.expected, [sam])
        XCTAssertGreaterThan(r.arrival(of: noor, at: 12_000).timeIntervalSince(plan[0]), 300)
        XCTAssertEqual(r.arrival(of: sam, at: 12_000), plan[1])
        r.session!.saw(sam.id, of: r, at: r.arrival(of: sam, at: 5000).addingTimeInterval(-60))
        XCTAssertEqual(r.session!.phase, .travel)
        XCTAssertEqual(r.session!.index, 1)
        XCTAssertLessThan(r.arrival(of: sam, at: 12_000).timeIntervalSince(plan[1]), -60)
        XCTAssertNil(r.session!.seenHere)
        r.session!.undo()
        XCTAssertEqual(r.expected, [sam])
        XCTAssertEqual(r.session!.phase, .wait)
    }

    func testOneRunnerMissedOfTwo() {
        var r = twoRunners
        let noor = r.runners[0], sam = r.runners[1], plan = r.arrival(of: sam, at: 12_000)
        r.session!.arrive()
        r.session!.saw(noor.id, of: r, at: r.arrival(of: noor, at: 5000))
        r.session!.skip(r.spots)
        XCTAssertEqual(r.session!.phase, .travel)
        XCTAssertNotNil(r.session!.results[0].time(of: noor.id))
        XCTAssertNil(r.session!.results[0].time(of: sam.id))
        XCTAssertEqual(r.arrival(of: sam, at: 12_000), plan)
    }

    func testAMissedSpotDoesNotPromiseTheNextOne() {
        var r = race
        r.spots = [Spot(metres: 2000, mode: .cycle), Spot(metres: 17_000, mode: .cycle)]
        r.session = RaceDaySession(start: r.start)
        r.session!.arrive()
        r.session!.skip(r.spots)
        let leg = planner.check(r)[1]
        XCTAssertEqual(leg.status, .comfortable)
        XCTAssertEqual(leg.leaving(at: leg.firstRunner.addingTimeInterval(-60)).status, .impossible)
        XCTAssertEqual(leg.leaving(at: r.start).status, .comfortable)
    }

    func testUndoOfALateStart() {
        var s = RaceDaySession(start: race.start)
        s.depart()
        s.started(at: race.start.addingTimeInterval(600))
        XCTAssertEqual(s.phase, .travel)
        s.undo()
        XCTAssertEqual(s.actualStart, race.start)
        XCTAssertEqual(s.phase, .travel)
    }

    func testARaceDayOfBuild3StillOpens() throws {
        let old = """
        {"actualStart":0,"phase":"wait","index":1,"results":[{"spot":"\(UUID())","metres":2000,"seenAt":700}],\
        "history":[{"phase":"leave","index":0,"results":[]}]}
        """
        var s = try JSONDecoder().decode(RaceDaySession.self, from: Data(old.utf8))
        XCTAssertEqual(s.sightings(of: UUID()).count, 1)
        s.undo()
        XCTAssertEqual(s.phase, .leave)
        XCTAssertEqual(s.actualStart, Date(timeIntervalSinceReferenceDate: 0))
    }

    func testNoRepeatedRoutesFarFromAStreet() {
        var w = RouteWatcher(), count = 0
        let t = race.start, plane = LocalPlane(origin: race.home!.coordinate)
        w.started(at: plane.origin, offset: 5, time: t)
        // The supporter walks into a park, 120 m from the closest street, and stands there for ten minutes.
        for s in 0..<600 {
            let y = min(120.0, Double(s) * 1.3), now = t.addingTimeInterval(Double(s)), here = plane.coordinate(Vec(x: 0, y: y))
            if w.needsRoute(at: here, offset: y, accuracy: 10, time: now) {
                count += 1
                w.started(at: here, offset: y, time: now)
            }
        }
        // Build 3 asked for a new route about each 6 seconds.
        XCTAssertLessThanOrEqual(count, 2)
        // Back on the street and then on a wrong street: a new route is useful again.
        let later = t.addingTimeInterval(700)
        XCTAssertFalse(w.needsRoute(at: plane.origin, offset: 5, accuracy: 10, time: later))
        let wrong = plane.coordinate(Vec(x: 100, y: 0))
        XCTAssertFalse(w.needsRoute(at: wrong, offset: 100, accuracy: 10, time: later.addingTimeInterval(30)))
        XCTAssertTrue(w.needsRoute(at: wrong, offset: 100, accuracy: 10, time: later.addingTimeInterval(36)))
    }
}

final class CarParkTests: XCTestCase {
    func testReadsCarParksAndMotorways() throws {
        let json = """
        {"elements":[
        {"type":"way","id":1,"nodes":[1,2],"geometry":[{"lat":0,"lon":0},{"lat":0,"lon":0.001}],"tags":{"highway":"motorway_link"}},
        {"type":"node","id":9,"lat":0.001,"lon":0.002,"tags":{"amenity":"parking","name":"Markt"}},
        {"type":"way","id":2,"nodes":[7,8,7],"center":{"lat":0.003,"lon":0.004},"tags":{"amenity":"parking"}}]}
        """
        let n = try Overpass.network(from: Data(json.utf8))
        XCTAssertEqual(n.ways.count, 1)
        XCTAssertEqual(n.ways[0].kind, .motorway)
        XCTAssertEqual(n.ways[0].flags, RoadNetwork.Flag.noFoot | RoadNetwork.Flag.noBicycle)
        XCTAssertEqual(n.carParks, [.init(coordinate: Coordinate(lat: 0.001, lon: 0.002), name: "Markt"), .init(coordinate: Coordinate(lat: 0.003, lon: 0.004), name: "")])
        XCTAssertNil(RoadGraph.speed(n.ways[0], .cycle))
        XCTAssertEqual(RoadGraph.speed(n.ways[0], .drive), 25)
    }

    func testAFarStartPlaceGetsTheMainRoads() {
        let race = LiegeTests.race
        XCTAssertFalse(Overpass.query(for: race.course, home: race.home?.coordinate).contains(#""^(motorway|trunk"#))
        XCTAssertTrue(Overpass.query(for: race.course, home: Coordinate(lat: 50.85, lon: 5.69)).contains(#""^(motorway|trunk"#))
    }
}
