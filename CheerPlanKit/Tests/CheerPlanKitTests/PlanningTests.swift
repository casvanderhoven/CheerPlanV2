import XCTest
@testable import CheerPlanKit

final class PlanningTests: XCTestCase {
    private let planner = Planner(router: Router(graph: LiegeTests.graph))

    private var race: Race {
        var r = LiegeTests.race
        r.travel = Travel(modes: [.cycle], busy: .most)
        r.spots = planner.suggest(r)
        return r
    }

    func testAPreviewSaysThatASpotBreaksThePlan() {
        let r = race, change = planner.adding(13_000, to: r)
        XCTAssertEqual(change.spot.metres, 13_000)
        XCTAssertEqual(change.spots.count, r.spots.count + 1)
        XCTAssertFalse(change.works)
        XCTAssertEqual(change.next?.spot.id, r.spots[change.index].id)
        XCTAssertEqual(change.legs.count, change.spots.count)
        var one = r
        one.spots = [r.spots[0]]
        XCTAssertTrue(planner.adding(one.course.length, to: one).works)
    }

    func testAMovedSpotStaysBetweenItsNeighbours() throws {
        let r = race, i = 2
        let far = try XCTUnwrap(planner.moving(i, to: 0, in: r))
        XCTAssertEqual(far.spot.metres, r.spots[1].metres + 300)
        XCTAssertEqual(far.spot.id, r.spots[i].id)
        XCTAssertNil(planner.moving(99, to: 0, in: r))
        // The course goes up and down the river. The finger is close to the other side, but the spot stays on its own part.
        let room = PlanChange.room(for: i, in: r), finger = r.course.coordinate(at: 7000)
        let hit = r.course.nearest(to: finger, in: room)
        XCTAssertTrue(room.contains(hit.metres))
        XCTAssertEqual(r.course.nearest(to: finger, in: 0...r.course.length).metres, r.course.nearest(to: finger).metres, accuracy: 2)
    }

    func testDutch() {
        Language.isDutch = true
        defer { Language.isDutch = false }
        let c = LiegeTests.race.course
        XCTAssertEqual(RouteStep(kind: .turn, angle: 90, road: "Kerkstraat", at: 0, coordinate: c.points[0]).sentence, "Sla rechtsaf naar Kerkstraat")
        XCTAssertEqual(RouteStep(kind: .turn, angle: -40, road: "", at: 0, coordinate: c.points[0]).sentence, "Houd links aan")
        XCTAssertEqual(RouteStep(kind: .park, angle: 0, road: "Kerkstraat", at: 0, coordinate: c.points[0], place: "P1").sentence, "Parkeer bij P1 en loop dan over Kerkstraat")
        XCTAssertEqual(Words.mark(6500, of: c, unit: .kilometres), "6,5 km")
        XCTAssertEqual(Words.place(6000, of: c, unit: .kilometres), "het punt op 6 km")
        XCTAssertEqual(Words.compass(350), "noorden")
        XCTAssertEqual(Race.names([Runner(name: "Noor", finishSeconds: 1), Runner(name: "Sam", finishSeconds: 1)]), "Noor en Sam")
    }
}
