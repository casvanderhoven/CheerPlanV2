import XCTest
@testable import CheerPlanKit

/// A faster search must give the same routes.
final class SpeedTests: XCTestCase {
    private let race = LiegeTests.race
    private let router = Router(graph: LiegeTests.graph)

    func testTheShortSearchGivesTheSameRoutes() {
        for mode in TravelMode.allCases {
            for (a, b) in [(1000.0, 5000.0), (5000, 9000), (9000, 17_000), (17_000, 21_000), (2000, 2400), (500, 20_000)] {
                let from = race.course.coordinate(at: a), to = race.course.coordinate(at: b)
                let fast = router.route(from: from, to: to, mode: mode)
                let full = router.tree(from: from, mode: mode).flatMap { router.route(in: $0, to: to) }
                XCTAssertEqual(fast?.seconds ?? -1, full?.seconds ?? -1, accuracy: 0.01, "\(mode) \(a) \(b)")
                XCTAssertEqual(fast?.line, full?.line)
            }
        }
    }

    func testAChangeOfOneSpotUsesTheOtherRoutesAgain() {
        var r = race
        r.spots = Planner(router: router).suggest(r, mode: .cycle)
        let p = Planner(router: router)
        let t0 = Date()
        _ = p.check(r)
        let first = Date().timeIntervalSince(t0), t1 = Date()
        for _ in 0..<20 { _ = p.check(r) }
        let again = Date().timeIntervalSince(t1) / 20
        print(String(format: "check: first %.1f ms, again %.2f ms", first * 1000, again * 1000))
        XCTAssertLessThan(again, first)
        XCTAssertEqual(p.check(r).map(\.route), Planner(router: router).check(r).map(\.route))
    }

    func testADraftEndsWhenTheSupporterChangesThePlan() {
        var r = race
        r.spots = Planner(router: nil).suggest(r, mode: .cycle)
        XCTAssertGreaterThan(r.spots.count, 2)
        r.draft = .init(mode: .cycle, spots: r.spots)
        XCTAssertEqual(r.draftMode, .cycle)
        XCTAssertNil(SharedRace(r).race.draft)
        r.spots.removeLast()
        XCTAssertNil(r.draftMode)
    }
}
