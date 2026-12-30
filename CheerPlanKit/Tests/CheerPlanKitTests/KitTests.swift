import XCTest
@testable import CheerPlanKit

private let start = Date(timeIntervalSince1970: 1_800_000_000)

/// A straight course to the north with streets on a 100 m grid around it.
func gridNetwork(_ size: Int32 = 21) -> RoadNetwork {
    var lat: [Int32] = [], lon: [Int32] = [], ways: [RoadNetwork.Way] = []
    let plane = LocalPlane(origin: Coordinate(lat: 0, lon: 0))
    for y in 0..<size { for x in 0..<size {
        let c = plane.coordinate(Vec(x: Double(x) * 100, y: Double(y) * 100))
        lat.append(Int32((c.lat * 1e6).rounded()))
        lon.append(Int32((c.lon * 1e6).rounded()))
    } }
    for y in 0..<size { ways.append(.init(nodes: (0..<size).map { y * size + $0 }, kind: .street, name: y + 1, flags: 0)) }
    for x in 0..<size { ways.append(.init(nodes: (0..<size).map { $0 * size + x }, kind: .street, name: size + x + 1, flags: 0)) }
    return RoadNetwork(lat: lat, lon: lon, names: [""] + (0..<size).map { "East \($0)" } + (0..<size).map { "North \($0)" }, ways: ways)
}

func at(_ x: Double, _ y: Double) -> Coordinate { LocalPlane(origin: Coordinate(lat: 0, lon: 0)).coordinate(Vec(x: x, y: y)) }

final class CourseTests: XCTestCase {
    func testDuplicatePointsAndDistance() throws {
        let c = try Course(points: [at(0, 0), at(0, 0), at(0, 1000), at(0, 1000), at(1000, 1000)])
        XCTAssertEqual(c.points.count, 3)
        XCTAssertEqual(c.length, 2000, accuracy: 3)
        XCTAssertEqual(c.coordinate(at: 1500).distance(to: at(500, 1000)), 0, accuracy: 2)
        XCTAssertEqual(c.bearing(at: 500), 0, accuracy: 1)
        XCTAssertThrowsError(try Course(points: [at(0, 0)]))
    }

    func testTapOnALongSegmentAndTwoPasses() throws {
        let c = try Course(points: [at(0, 0), at(0, 3000), at(40, 3000), at(40, 0)])
        XCTAssertEqual(c.nearest(to: at(-10, 1700)).metres, 1700, accuracy: 5)
        let passes = c.passes(near: at(20, 1000), within: 60)
        XCTAssertEqual(passes.count, 2)
        XCTAssertEqual(passes[0].metres, 1000, accuracy: 5)
        XCTAssertEqual(passes[1].metres, 5040, accuracy: 10)
        XCTAssertGreaterThan(c.side(of: at(15, 1000), near: 1000), 0)
        XCTAssertLessThan(c.side(of: at(-15, 1000), near: 1000), 0)
    }

    func testGPX() throws {
        let xml = """
        <?xml version="1.0"?><gpx xmlns:a="x"><metadata><name>City run</name></metadata><trk><name>Other</name><trkseg>\
        <trkpt lat="0" lon="0"><ele>1</ele></trkpt><trkpt lat="0.01" lon="0"/></trkseg></trk></gpx>
        """
        let g = try GPXFile(data: Data(xml.utf8))
        XCTAssertEqual(g.name, "City run")
        XCTAssertEqual(g.course.length, 1112, accuracy: 2)
        XCTAssertThrowsError(try GPXFile(data: Data("hello".utf8)))
        XCTAssertThrowsError(try GPXFile(data: Data("<gpx></gpx>".utf8)))
    }
}

final class RouterTests: XCTestCase {
    let course = try! Course(points: [at(1000, -100), at(1000, 2100)])

    func testTurnBackOnAClosedRoad() throws {
        let open = Router(graph: RoadGraph(network: gridNetwork(), course: course))
        let old = try XCTUnwrap(open.route(from: at(100, 100), to: at(100, 900), mode: .cycle))
        XCTAssertEqual(old.steps[0].sentence, "Start on North 1")
        // The supporter is at 350 m, between the junctions at 300 m and 400 m.
        let closed = [at(100, 400), at(100, 500)], progress = 350.0
        let entry = old.entry(to: closed, before: progress)
        XCTAssertEqual(entry, 300, accuracy: 6)
        XCTAssertEqual(old.entry(to: closed, before: 200), 200)
        let graph = RoadGraph(network: gridNetwork(), course: course, closures: [Closure(name: "North 1", lines: [closed])])
        let new = try XCTUnwrap(Router(graph: graph).route(from: old.coordinate(at: entry), to: at(100, 900), mode: .cycle))
        let r = new.afterReturn(along: old, from: progress, to: entry)
        XCTAssertEqual(r.line.count, r.cumulative.count)
        XCTAssertEqual(r.length, new.length + 50, accuracy: 12)
        XCTAssertGreaterThan(r.movingSeconds, new.movingSeconds)
        XCTAssertEqual(r.steps[0].action, "Turn around")
        XCTAssertEqual(abs(r.steps[1].angle), 90, accuracy: 12)
        XCTAssertTrue(r.steps[1].sentence.contains(" onto East"))
        XCTAssertEqual(r.steps.last?.at ?? 0, r.length, accuracy: 0.1)
        XCTAssertTrue(zip(r.cumulative, r.cumulative.dropFirst()).allSatisfy { $0 <= $1 })
    }

    func testRouteCrossesTheCourseAndSaysSo() throws {
        let r = try XCTUnwrap(Router(graph: RoadGraph(network: gridNetwork(), course: course)).route(from: at(500, 500), to: at(1500, 500), mode: .walk))
        XCTAssertEqual(r.length, 1000, accuracy: 10)
        XCTAssertEqual(r.crossings.count, 1)
        XCTAssertEqual(r.crossings.first?.at ?? 0, 500, accuracy: 40)
        XCTAssertEqual(r.steps.first?.road, "East 5")
        XCTAssertEqual(r.steps.last?.kind, .arrive)
    }

    func testCourseThatNobodyCanCross() {
        let g = RoadGraph(network: gridNetwork(), course: course, rules: CourseRules(canCross: false))
        XCTAssertNil(Router(graph: g).route(from: at(500, 500), to: at(1500, 500), mode: .walk))
        XCTAssertNotNil(Router(graph: g).route(from: at(500, 500), to: at(700, 900), mode: .walk))
    }

    func testCarParksOutsideTheClosedCourse() throws {
        let r = try XCTUnwrap(Router(graph: RoadGraph(network: gridNetwork(), course: course)).route(from: at(100, 100), to: at(1000, 1500), mode: .drive))
        let park = try XCTUnwrap(r.parking)
        XCTAssertGreaterThan(abs(LocalPlane(origin: at(0, 0)).point(park).x - 1000), 50)
        XCTAssertTrue(r.steps.contains { $0.kind == .park })
    }

    func testClosedRoadGivesAnotherRoute() throws {
        let open = RoadGraph(network: gridNetwork(), course: course)
        let road = try XCTUnwrap(open.road(near: at(350, 503)))
        XCTAssertEqual(road.name, "East 5")
        XCTAssertEqual(road.line.count, 2)
        let closure = Closure(name: road.name, lines: [road.line])
        let r = try XCTUnwrap(Router(graph: RoadGraph(network: gridNetwork(), course: course, closures: [closure])).route(from: at(200, 500), to: at(600, 500), mode: .cycle))
        XCTAssertEqual(r.length, 600, accuracy: 10)
        XCTAssertFalse(r.line.contains { c in zip(road.line, road.line.dropFirst()).contains { a, b in
            c.distance(to: Coordinate(lat: (a.lat + b.lat) / 2, lon: (a.lon + b.lon) / 2)) < 20 } })
        // Only cars must avoid this one.
        let cars = RoadGraph(network: gridNetwork(), course: course, closures: [Closure(name: "", lines: [road.line], scope: .cars)])
        XCTAssertEqual(try XCTUnwrap(Router(graph: cars).route(from: at(200, 500), to: at(600, 500), mode: .cycle)).length, 400, accuracy: 10)
        XCTAssertEqual(open.lines(named: "East 5").count, 1)
    }

    func testTurnsAndProgress() throws {
        let r = try XCTUnwrap(Router(graph: RoadGraph(network: gridNetwork(), course: course)).route(from: at(200, 200), to: at(200, 700), mode: .walk))
        XCTAssertEqual(r.steps.count, 2)
        XCTAssertEqual(r.progress(of: at(205, 450)).metres, 250, accuracy: 6)
        XCTAssertEqual(r.bearing(at: 200), 0, accuracy: 2)
        XCTAssertEqual(RouteStep(kind: .turn, angle: -90, road: "", at: 0, coordinate: at(0, 0)).action, "Turn left")
    }
}

final class OverpassTests: XCTestCase {
    func testReadsWaysAndFlags() throws {
        let json = """
        {"elements":[
        {"type":"way","id":1,"nodes":[1,2,3],"geometry":[{"lat":0,"lon":0},{"lat":0,"lon":0.001},{"lat":0,"lon":0.002}],"tags":{"highway":"residential","name":"A","oneway":"yes"}},
        {"type":"way","id":2,"nodes":[3,4],"geometry":[{"lat":0,"lon":0.002},{"lat":0.001,"lon":0.002}],"tags":{"highway":"cycleway","bridge":"yes"}},
        {"type":"way","id":3,"nodes":[3,5],"geometry":[{"lat":0,"lon":0.002},{"lat":0.002,"lon":0.002}],"tags":{"highway":"construction"}},
        {"type":"way","id":4,"nodes":[3,6],"geometry":[{"lat":0,"lon":0.002},{"lat":0.003,"lon":0.002}],"tags":{"highway":"service","access":"private"}}]}
        """
        let n = try Overpass.network(from: Data(json.utf8))
        XCTAssertEqual(n.ways.count, 2)
        XCTAssertEqual(n.lat.count, 4)
        XCTAssertEqual(n.ways[0].flags, RoadNetwork.Flag.oneWay | RoadNetwork.Flag.oneWayForBicycles)
        XCTAssertEqual(n.ways[1].flags, RoadNetwork.Flag.bridgeOrTunnel)
        XCTAssertThrowsError(try Overpass.network(from: Data("{\"elements\":[]}".utf8)))
        XCTAssertThrowsError(try Overpass.network(from: Data("{\"elements\":[],\"remark\":\"runtime error: out of memory\"}".utf8)))
    }
}

final class LiegeTests: XCTestCase {
    static let race = try! ExampleRace.race(start: start)
    static let network = try! ExampleRace.network()
    static let graph = RoadGraph(network: network, course: race.course)

    func testRealRoute() throws {
        let c = Self.race.course, r = try XCTUnwrap(Router(graph: Self.graph).route(from: c.coordinate(at: 2000), to: c.coordinate(at: 6000), mode: .cycle))
        print("cycle 2-6:", Int(r.length), "m", Int(r.seconds / 60), "min", r.steps.map { "\($0.action) \($0.road) @\(Int($0.at))" }, "cross", r.crossings.map { "\($0.road)@\(Int($0.at))" })
        XCTAssertGreaterThan(r.length, 3500)
        XCTAssertFalse(r.isEstimate)
        XCTAssertLessThan(r.steps.count, 30)
    }

    func testSuggestedPlansAreComfortable() throws {
        for mode in TravelMode.onStreets {
            var race = Self.race
            race.travel = Travel(modes: [mode], busy: .most)
            let p = Planner(router: Router(graph: Self.graph)), t = Date()
            race.spots = p.suggest(race, mode: mode)
            let legs = p.check(race)
            print(mode, String(format: "%.1f s", Date().timeIntervalSince(t)), legs.map { "\(Words.mark($0.spot.metres, of: race.course, unit: .kilometres)) \(Words.minutes($0.travelSeconds))min \($0.words) x\($0.route?.crossings.count ?? 0)" })
            XCTAssertGreaterThanOrEqual(race.spots.count, mode == .walk ? 2 : 4)
            XCTAssertTrue(legs.allSatisfy { $0.status != .impossible })
            XCTAssertEqual(race.spots.last?.metres, race.course.length)
        }
    }

    func testRepairs() throws {
        var race = Self.race
        race.spots = [Spot(metres: 2000, mode: .walk), Spot(metres: 6000, mode: .walk), Spot(metres: race.course.length, mode: .cycle)]
        let p = Planner(router: Router(graph: Self.graph))
        XCTAssertEqual(p.check(race)[1].status, .impossible)
        let fixes = p.repairs(race, index: 1)
        print("repairs", fixes.map { "\($0.kind) \($0.leg?.words ?? "")" })
        XCTAssertTrue(fixes.contains { if case .move = $0.kind { true } else { false } })
        XCTAssertEqual(fixes.last?.kind, .skip)
        for f in fixes { XCTAssertTrue(p.check(race, spots: f.spots).allSatisfy { $0.status != .impossible }) }
    }

    func testTwoRunners() throws {
        var race = Self.race
        race.runners.append(Runner(name: "Sam", finishSeconds: 9000, startOffset: 600))
        race.spots = Planner(router: Router(graph: Self.graph)).suggest(race, mode: .cycle)
        for leg in Planner(router: Router(graph: Self.graph)).check(race).dropFirst() {
            XCTAssertGreaterThan(leg.lastRunner, leg.firstRunner)
            XCTAssertEqual(leg.status, .comfortable)
        }
    }

    func testStreetsDoNotFail() {
        let g = Self.graph
        XCTAssertGreaterThan(g.streetNames.count, 200)
        XCTAssertNotNil(g.road(near: Self.race.home!.coordinate, within: 200))
    }
}

final class RaceDayTests: XCTestCase {
    func make() -> Race {
        var r = Race(name: "Test", start: start, course: try! Course(points: [at(0, 0), at(0, 10_000)]), runners: [Runner(name: "Noor", finishSeconds: 3600)])
        r.spots = [Spot(metres: 2000, mode: .walk), Spot(metres: 6000, mode: .cycle), Spot(metres: r.course.length, mode: .cycle)]
        r.session = RaceDaySession(start: start)
        return r
    }

    func testTheClockNeverRecordsASighting() {
        var r = make()
        r.session!.depart()
        r.session!.arrive()
        let late = r.lastArrival(at: 2000).addingTimeInterval(1200)
        XCTAssertTrue(r.isOverdue(at: late))
        XCTAssertEqual(r.session!.phase, .wait)
        XCTAssertEqual(r.session!.sightings.count, 0)
    }

    func testASightingCorrectsLaterTimes() {
        var r = make()
        let plan = r.firstArrival(at: 6000), seen = r.firstArrival(at: 2000).addingTimeInterval(120)
        r.session!.depart()
        r.session!.arrive()
        r.session!.saw(r.spots, at: seen)
        XCTAssertEqual(r.session!.phase, .travel)
        XCTAssertEqual(r.session!.index, 1)
        XCTAssertGreaterThan(r.firstArrival(at: 6000), plan.addingTimeInterval(120))
        r.session!.undo()
        XCTAssertEqual(r.session!.phase, .wait)
        XCTAssertEqual(r.firstArrival(at: 6000), plan)
    }

    func testALateStartDoesNotChangeThePaceMuch() throws {
        let c = try Course(points: [at(0, 0), at(0, 21_000)])
        var r = Race(name: "Half", start: start, course: c, runners: [Runner(name: "Noor", finishSeconds: 7200)],
                     spots: [Spot(metres: 1000, mode: .cycle), Spot(metres: 12_000, mode: .cycle), Spot(metres: 21_000, mode: .cycle)],
                     session: RaceDaySession(start: start))
        let plan = r.firstArrival(at: 9000)
        r.session!.arrive()
        r.session!.saw(r.spots, at: r.firstArrival(at: 1000).addingTimeInterval(240))
        let delay = r.firstArrival(at: 9000).timeIntervalSince(plan)
        XCTAssertGreaterThan(delay, 240)
        XCTAssertLessThan(delay, 400)
        // After halfway, a slow pace counts fully.
        r.session!.arrive()
        r.session!.saw(r.spots, at: start.addingTimeInterval(7200 * 12.0 / 21 * 1.2))
        XCTAssertEqual(r.firstArrival(at: 21_000).timeIntervalSince(start), 7200 * 1.2, accuracy: 5)
    }

    func testMinutesOnAClock() {
        let a = Date(timeIntervalSince1970: 600 * 60 + 5), b = Date(timeIntervalSince1970: 610 * 60 + 50)
        XCTAssertEqual(Words.minutes(from: a, to: b), 10)
        XCTAssertEqual(Words.minutes(from: b, to: a), -10)
        XCTAssertEqual(Words.distance(998, unit: .kilometres), "1.0 km")
        XCTAssertEqual([12, 119, 185, 9259].map(Words.span), ["12 min", "119 min", "3 h", "6 days"])
    }

    func testMissedAndFinished() {
        var r = make()
        r.session!.depart()
        r.session!.arrive()
        r.session!.skip(r.spots)
        XCTAssertEqual(r.session!.phase, .missed)
        r.session!.depart()
        r.session!.arrive()
        r.session!.saw(r.spots, at: start.addingTimeInterval(2200))
        r.session!.arrive()
        r.session!.saw(r.spots, at: start.addingTimeInterval(3700))
        XCTAssertEqual(r.session!.phase, .finished)
        XCTAssertEqual(r.session!.results.count, 3)
        XCTAssertEqual(r.session!.sightings.count, 2)
        r.session!.saw(r.spots, at: start)
        XCTAssertEqual(r.session!.results.count, 3)
    }

    func testAlertsAndDelayedStart() {
        var r = make()
        let legs = Planner(router: nil).check(r)
        let a = r.alerts(legs, after: start.addingTimeInterval(-7200), unit: .kilometres) { _ in "T" }
        XCTAssertEqual(a.count, 6)
        XCTAssertEqual(a.first?.id, "leave-0")
        r.session!.actualStart = start.addingTimeInterval(900)
        XCTAssertEqual(r.firstArrival(at: 0).timeIntervalSince(start), 900, accuracy: 1)
    }

    func testSharedFileIsPrivate() throws {
        var r = make()
        r.home = Place(name: "Secret address", coordinate: at(5, 5))
        let data = try SharedRace(r).data()
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("Secret"))
        let back = try SharedRace.race(from: data)
        XCTAssertNil(back.home)
        XCTAssertNil(back.session)
        XCTAssertNotEqual(back.id, r.id)
        XCTAssertEqual(back.spots, r.spots)
        XCTAssertThrowsError(try SharedRace.race(from: Data("{\"version\":99}".utf8)))
        XCTAssertThrowsError(try SharedRace.race(from: Data("x".utf8)))
    }
}

/// Uses the real street service. It runs only when CHEERPLAN_LIVE is set.
final class LiveTests: XCTestCase {
    func testRealDownload() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["CHEERPLAN_LIVE"] == nil)
        let race = try ExampleRace.race(start: start)
        let net = try await StreetDownload.network(for: race.course, home: race.home?.coordinate)
        print("live download:", net.ways.count, "ways,", net.lat.count, "nodes")
        let p = Planner(router: Router(graph: RoadGraph(network: net, course: race.course)))
        XCTAssertGreaterThanOrEqual(p.suggest(race, mode: .cycle).count, 3)
    }
}
