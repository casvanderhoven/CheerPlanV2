import XCTest
@testable import CheerPlanKit

final class TravelTests: XCTestCase {
    private let planner = Planner(router: Router(graph: LiegeTests.graph))

    private func plan(_ modes: [TravelMode], _ busy: Travel.Busy, finish: Double = 7200) -> (race: Race, legs: [LegCheck]) {
        var r = LiegeTests.race
        r.runners[0].finishSeconds = finish
        r.travel = Travel(modes: modes, busy: busy)
        r.spots = planner.suggest(r)
        let legs = planner.check(r)
        print(modes, busy, legs.map { "\(Words.mark($0.spot.metres, of: r.course, unit: .kilometres)) \($0.spot.mode) \(Words.minutes($0.travelSeconds))min \($0.words)" })
        return (r, legs)
    }

    func testACalmerDayHasMoreTimeLeft() {
        var spots: [Int] = []
        for busy in Travel.Busy.allCases {
            let (r, legs) = plan([.cycle], busy)
            spots.append(r.spots.count)
            for l in legs { XCTAssertGreaterThanOrEqual(l.spareSeconds, Planner.buffer(l.travelSeconds, busy)) }
            if busy != .most { XCTAssertTrue(legs.allSatisfy { $0.status == .comfortable }) }
        }
        XCTAssertEqual(spots, spots.sorted())
        XCTAssertLessThan(spots[0], spots[2])
        XCTAssertEqual(spots[1], 3, "The onboarding design shows this plan")
    }

    func testTwoMinutesIsTight() {
        XCTAssertEqual(Planner.status(120, travel: 1140), .tight)
        XCTAssertEqual(Planner.status(300, travel: 600), .comfortable)
        XCTAssertEqual(Planner.status(-1, travel: 600), .impossible)
    }

    func testEachChoiceOfModesGivesAPlan() {
        for modes in [[.walk], [.walk, .cycle], [.walk, .transit], [.drive, .walk], [.transit], TravelMode.allCases] as [[TravelMode]] {
            for finish in [4500.0, 7200, 10_800] {
                let (r, legs) = plan(modes, .normal, finish: finish)
                XCTAssertFalse(r.spots.isEmpty)
                XCTAssertTrue(legs.allSatisfy { $0.status == .comfortable }, "\(modes)")
                XCTAssertTrue(r.spots.allSatisfy { modes.contains($0.mode) || $0.mode == .walk })
                // A bicycle cannot stay behind in the middle of the day.
                if r.spots.contains(where: { $0.mode == .cycle }) { XCTAssertTrue(r.spots.allSatisfy { $0.mode == .cycle }) }
            }
        }
    }

    func testMoreModesNeverGiveFewerSpots() {
        XCTAssertGreaterThanOrEqual(plan([.walk, .cycle], .normal).race.spots.count, plan([.walk], .normal).race.spots.count)
        XCTAssertGreaterThanOrEqual(plan([.walk, .transit], .normal).race.spots.count, plan([.walk], .normal).race.spots.count)
    }

    func testExtraTime() throws {
        let c = LiegeTests.race.course, a = c.coordinate(at: 2000), b = c.coordinate(at: 6000)
        let slow = Router(graph: RoadGraph(network: LiegeTests.network, course: c, rules: CourseRules(slow: true)))
        for mode in [TravelMode.walk, .cycle] {
            let normal = try XCTUnwrap(Router(graph: LiegeTests.graph).route(from: a, to: b, mode: mode)), long = try XCTUnwrap(slow.route(from: a, to: b, mode: mode))
            XCTAssertGreaterThan(long.seconds, normal.seconds * 1.15)
            XCTAssertEqual(long.clock.last ?? 0, long.movingSeconds, accuracy: 30)
        }
    }

    func testAnOwnTimeBelongsToOneTrip() {
        var r = LiegeTests.race
        r.spots = [Spot(metres: 2000, mode: .walk), Spot(metres: 10_000, mode: .transit)]
        XCTAssertEqual(planner.check(r)[1].route?.isEstimate, true)
        r.spots[1].own = .init(from: r.course.coordinate(at: 2000), to: r.course.coordinate(at: 10_000), seconds: 1500)
        XCTAssertEqual(planner.check(r)[1].travelSeconds, 1500)
        XCTAssertEqual(planner.check(r)[1].route?.isEstimate, false)
        r.spots[0].metres = 4000
        XCTAssertNotEqual(planner.check(r)[1].travelSeconds, 1500)
    }

    func testTheFriendGetsNoTravelChoices() throws {
        var r = LiegeTests.race
        r.travel = Travel(modes: [.transit], busy: .calm)
        r.rules.slow = true
        r.reminder = true
        r.spots = [Spot(metres: 2000, mode: .transit)]
        r.spots[0].own = .init(from: r.home!.coordinate, to: r.course.coordinate(at: 2000), seconds: 900)
        let data = try SharedRace(r).data(), text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains(#""version":2"#))
        XCTAssertFalse(text.contains("50.660752"))
        let back = try SharedRace.race(from: data)
        XCTAssertNil(back.travel)
        XCTAssertNil(back.rules.slow)
        XCTAssertNil(back.reminder)
        r.spots[0].mode = .cycle
        XCTAssertEqual(SharedRace(r).version, 1)
    }

    func testTheClockAtTheRaceStaysTheSame() throws {
        let home = try XCTUnwrap(TimeZone(identifier: "Europe/Amsterdam")), away = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        var c = Calendar(identifier: .gregorian)
        c.timeZone = home
        var r = LiegeTests.race
        r.start = try XCTUnwrap(c.date(from: DateComponents(year: 2027, month: 11, day: 7, hour: 9, minute: 40)))
        r = r.inZone(home)
        XCTAssertEqual(r.inZone(home).start, r.start)
        let there = r.inZone(away)
        c.timeZone = away
        XCTAssertEqual(c.dateComponents([.day, .hour, .minute], from: there.start), DateComponents(day: 7, hour: 9, minute: 40))
        XCTAssertEqual(there.inZone(home).start, r.start)
        r.session = RaceDaySession(start: r.start)
        XCTAssertEqual(r.inZone(away).start, r.start, "Never during race day")
    }

    func testAGuessGivesAWiderWindow() {
        var r = LiegeTests.race
        let known = r.window(at: 10_000)
        r.runners[0].isGuess = true
        let guess = r.window(at: 10_000)
        XCTAssertLessThan(guess.lowerBound, known.lowerBound)
        XCTAssertGreaterThan(guess.upperBound, known.upperBound)
        XCTAssertEqual(Runner.Level.average.seconds(for: 21_097.5), 7500)
        XCTAssertEqual(Runner.Level.allCases.map { $0.seconds(for: 42_195) }, [12_600, 15_600, 19_500], accuracy: 600)
    }

    func testTheStreetRequestDoesNotContainTheStartPlace() {
        let r = LiegeTests.race
        for home in [r.home!.coordinate, Coordinate(lat: 50.85123, lon: 5.69217), Coordinate(lat: -33.86882, lon: 151.20929)] {
            let q = Overpass.query(for: r.course, home: home)
            for digits in ["%.3f", "%.4f"] {
                for v in [home.lat, home.lon] { XCTAssertFalse(q.contains(String(format: digits, v)), q) }
            }
        }
    }

    func testAnOldFileOpens() throws {
        let data = try JSONEncoder().encode(LiegeTests.race)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for k in ["travel", "zone", "reminder"] { json[k] = nil }
        let r = try JSONDecoder().decode(Race.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(r.busy, .normal)
        XCTAssertFalse(planner.suggest(r).isEmpty)
    }
}

private func XCTAssertEqual(_ a: [Double], _ b: [Double], accuracy: Double) {
    XCTAssertEqual(a.count, b.count)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy) }

    /// A plan by metro uses the times from Apple Maps, and leaves directly after the runner.
    func testTimesFromAppleMaps() throws {
        var r = try ExampleRace.race(start: Date(timeIntervalSince1970: 1_800_000_000))
        r.travel = Travel(modes: [.transit], busy: .normal)
        let planner = Planner(router: nil), now = r.start.addingTimeInterval(-5 * 86_400)
        var known: [Spot.OwnTime] = []
        for _ in 0..<6 {
            let trips = planner.transitTrips(r, spots: planner.suggest(r, known: known, looksUp: true), now: now)
            if trips.isEmpty { break }
            XCTAssertEqual(trips.filter(\.arrives).count, trips.first?.arrives == true ? 1 : 0)
            known += trips.map { .init(from: $0.from, to: $0.to, seconds: 600, checked: now, at: $0.at) }
        }
        r.spots = planner.suggest(r, known: known)
        XCTAssertGreaterThan(r.spots.count, 1)
        XCTAssertTrue(planner.transitTrips(r, spots: r.spots, now: now).isEmpty)
        for leg in planner.check(r) {
            XCTAssertEqual(leg.travelSeconds, 600)
            XCTAssertEqual(leg.route?.isEstimate, false)
            if let free = leg.free { XCTAssertEqual(leg.leaveBy, free) }
        }
        // The next day, or with a later start, the times are old. A typed time stays.
        XCTAssertFalse(planner.transitTrips(r, spots: r.spots, now: now.addingTimeInterval(90_000)).isEmpty)
        var later = r
        later.start += 1800
        XCTAssertEqual(planner.transitTrips(later, spots: r.spots, now: now).count, r.spots.count)
        for i in r.spots.indices { r.spots[i].own?.checked = nil }
        XCTAssertTrue(planner.transitTrips(r, spots: r.spots, now: now.addingTimeInterval(90_000)).isEmpty)
    }

    /// The first trip never leaves after the metro that Apple Maps gave.
    func testFirstMetroIsNotMissed() throws {
        var r = try ExampleRace.race(start: Date(timeIntervalSince1970: 1_800_000_000))
        r.spots = [Spot(metres: 5000, mode: .transit)]
        let planner = Planner(router: nil), trip = try XCTUnwrap(planner.transitTrips(r, spots: r.spots, now: r.start).first)
        XCTAssertTrue(trip.arrives)
        for seconds in [600.0, 3600, 7200] {
            r.spots[0].own = .init(from: trip.from, to: trip.to, seconds: seconds, checked: r.start, at: trip.at)
            XCTAssertLessThanOrEqual(try XCTUnwrap(planner.check(r).first).leaveBy, trip.at.addingTimeInterval(-seconds))
        }
    }
}
