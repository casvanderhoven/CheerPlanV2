import XCTest
@testable import CheerPlanKit

final class RaceListTests: XCTestCase {
    private let list = RaceList(races: [
        .init(id: "b", name: "NN Marathon Rotterdam", country: "NL", date: "2027-04-11", time: "10:00", metres: 42_195, ready: true),
        .init(id: "a", name: "Semi-marathon de Liège", country: "BE", date: "2027-03-01", metres: 21_097, ready: false),
        .init(id: "old", name: "Old race", country: "NL", date: "2026-03-01", metres: 10_000, ready: true)
    ])
    private let now = ISO8601DateFormatter().date(from: "2026-12-30T12:00:00Z")!

    func testCourseOfAnEarlierYear() {
        func year(_ y: Int?, ready: Bool = true) -> Int? { RaceList.Entry(id: "a", name: "A", country: "NL", date: "2027-04-11", metres: 1, ready: ready, courseYear: y).earlierCourse }
        XCTAssertEqual(year(2026), 2026)
        XCTAssertNil(year(2027))
        XCTAssertNil(year(nil))
        XCTAssertNil(year(2025, ready: false))
    }

    func testBundledListIsCorrect() throws {
        let races = RaceList.bundled().races
        XCTAssertGreaterThan(races.count, 10)
        XCTAssertEqual(Set(races.map(\.id)).count, races.count)
        XCTAssertTrue(races.allSatisfy { $0.isSafe && $0.start() != nil && $0.source?.hasPrefix("https://") == true })
    }

    func testListHasComingRacesInOrder() {
        XCTAssertEqual(list.coming(from: now).map(\.id), ["a", "b"])
    }

    func testRaceOfTodayStays() throws {
        let start = try XCTUnwrap(list.races[0].start())
        XCTAssertEqual(list.coming(from: start.addingTimeInterval(3600)).map(\.id), ["b"])
    }

    func testSearchIgnoresAccentsAndFindsTheCountry() {
        let country = { (c: String) in c == "BE" ? "Belgium" : "Netherlands" }
        XCTAssertEqual(list.coming("liege", from: now, countryName: country).map(\.id), ["a"])
        XCTAssertEqual(list.coming("BELG semi", from: now, countryName: country).map(\.id), ["a"])
        XCTAssertEqual(list.coming("rotterdam belgium", from: now, countryName: country).map(\.id), [])
    }

    /// 10:00 at the race stays 10:00 on the iPhone, in each time zone.
    func testStartIsATimeOnTheClock() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York")), start = try XCTUnwrap(list.races[0].start(in: zone))
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        XCTAssertEqual(c.dateComponents([.month, .day, .hour], from: start), DateComponents(month: 4, day: 11, hour: 10))
    }

    func testListIgnoresUnsafeAndWrongRaces() throws {
        let bad = RaceList(races: list.races + [.init(id: "../x", name: "X", country: "NL", date: "2027-01-01", metres: 1, ready: true),
                                                .init(id: "x", name: "X", country: "NL", date: "soon", metres: 1, ready: true)])
        XCTAssertEqual(try RaceList(data: JSONEncoder().encode(bad)).races.count, 3)
    }

    func testFileKeepsTheRace() throws {
        let made = try ExampleRace.prepared(), read = try PreparedRace(data: made.data(), id: "liege-half")
        XCTAssertEqual(try read.course().length, try made.course().length, accuracy: 1)
        XCTAssertEqual(read.network?.ways.count, made.network?.ways.count)
        XCTAssertTrue(read.closures.allSatisfy(\.isFromList))
        XCTAssertThrowsError(try PreparedRace(data: made.data(), id: "other"))
        let newer = Data(#"{"version": 9, "id": "liege-half"}"#.utf8)
        XCTAssertThrowsError(try PreparedRace(data: newer, id: "liege-half")) { XCTAssertEqual($0 as? PreparedRace.Failure, .newerVersion) }
    }

    /// New closures from the list keep the Dutch closures, the roads of the supporter and the opened roads.
    func testUpdateKeepsOtherSourcesAndChoices() throws {
        var race = try ExampleRace.race(start: now)
        var dutch = Closure(name: "Dutch", lines: [[race.course.points[0], race.course.points[1]]])
        dutch.official = .init(id: "NDW1", authority: "x", reason: .event, from: now, until: nil, bothWays: true)
        race.closures = [Closure(name: "Own", lines: []), dutch]
        let file = try PreparedRace(data: ExampleRace.prepared().data(), id: "liege-half")
        race.use(closuresOf: file)
        XCTAssertEqual(race.closures.count, 3)
        let i = try XCTUnwrap(race.closures.firstIndex(where: \.isFromList))
        race.closures[i].official?.reopened = true
        race.use(closuresOf: file)
        XCTAssertEqual(race.closures.count, 3)
        XCTAssertTrue(try XCTUnwrap(race.closures.first(where: \.isFromList)).isOpen)
        race.closures = OfficialClosures.update(race.closures, with: [])
        XCTAssertEqual(race.closures.map(\.name), ["Own", "Rue Hors-Château"])
    }

    func testClosureTimesAreTimesAtTheRace() throws {
        var file = try ExampleRace.prepared(), race = try ExampleRace.race(start: now)
        file.zone = "Australia/Sydney"
        // 6:00 in Sydney, where the time is 11 hours later.
        file.closures[0].official?.from = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-02-06T19:00:00Z"))
        race.use(closuresOf: file, in: try XCTUnwrap(TimeZone(identifier: "UTC")))
        XCTAssertEqual(race.closures.first?.official?.from, ISO8601DateFormatter().date(from: "2027-02-07T06:00:00Z"))
    }

    // MARK: Two tasks

    private func street(_ name: String, from: String = "2027-04-11T06:00:00Z", url: String = "https://example.com") -> String {
        #"{"street": "\#(name)", "authority": "Town", "reason": "event", "from": "\#(from)", "url": "\#(url)", "quote": "The street is closed."}"#
    }

    private func found(_ streets: [String], at time: String = "2027-04-01T12:00:00Z") throws -> ClosureInput {
        try ClosureInput(data: Data(#"{"checked": "\#(time)", "sources": [{"name": "Town", "url": "https://example.com"}], "closed": [\#(streets.joined(separator: ","))]}"#.utf8))
    }

    private func review(_ agreed: [String], doubts: [String] = [], opened: [String] = [], at time: String = "2027-04-01T13:00:00Z") throws -> ClosureReview {
        let d = doubts.map { #"{"street": "\#($0)", "why": "The page has another date"}"# }.joined(separator: ","), o = opened.map { "\"\($0)\"" }.joined(separator: ",")
        return try ClosureReview(data: Data(#"{"reviewed": "\#(time)", "agreed": [\#(agreed.joined(separator: ","))], "doubts": [\#(d)], "opened": [\#(o)]}"#.utf8))
    }

    private func file() throws -> (file: PreparedRace, streets: [String]) {
        var file = try ExampleRace.prepared()
        file.closures = []
        let names = try XCTUnwrap(file.network?.names.filter { $0.hasPrefix("Rue") && $0.contains("é") && !$0.contains("\"") })
        return (file, Array(names.prefix(3)))
    }

    func testBothTasksAgree() throws {
        var (file, names) = try file()
        // Capital letters and a missing accent make no difference.
        let s = street(names[0].uppercased().replacingOccurrences(of: "É", with: "E"))
        let report = try file.use(found([s]), review([s]))
        XCTAssertTrue(report.isClear)
        XCTAssertEqual(file.closures.count, 1)
        XCTAssertFalse(file.closures[0].closes(.walk))
        XCTAssertTrue(file.closures[0].closes(.drive))
    }

    func testOnlyAgreedClosuresGoIntoTheFile() throws {
        var (file, names) = try file()
        let all = names.map { street($0) }
        // The first is correct, the second task doubts the second one, and nobody reviewed the third one.
        let report = try file.use(found(all + [street("Nowhere Street")]), review([all[0], all[1], street("Nowhere Street")], doubts: [names[1]]))
        XCTAssertEqual(file.closures.map(\.name), [names[0]])
        XCTAssertEqual(report.disputed.map(\.street), [names[1], names[2]])
        XCTAssertEqual(report.notOnMap, ["Nowhere Street"])
        XCTAssertFalse(report.isClear)
    }

    func testChangeAfterTheReviewNeedsANewReview() throws {
        var (file, names) = try file()
        let report = try file.use(found([street(names[0], from: "2027-04-11T09:00:00Z")]), review([street(names[0])]))
        XCTAssertTrue(file.closures.isEmpty)
        XCTAssertEqual(report.disputed.count, 1)
        XCTAssertThrowsError(try file.use(found([], at: "2027-04-02T12:00:00Z"), review([]))) { XCTAssertEqual($0 as? ClosureInput.Failure, .oldReview) }
    }

    /// The second task can also find a street that the first one missed.
    func testMissedStreetIsReported() throws {
        var (file, names) = try file()
        XCTAssertEqual(try file.use(found([]), review([], doubts: [names[0]])).disputed.map(\.street), [names[0]])
    }

    func testClosureOnlyDisappearsAfterReview() throws {
        var (file, names) = try file()
        _ = try file.use(found([street(names[0])]), review([street(names[0])]))
        XCTAssertEqual(try file.use(found([]), review([])).kept, [names[0]])
        XCTAssertEqual(file.closures.count, 1)
        XCTAssertTrue(try file.use(found([]), review([], opened: [names[0]])).isClear)
        XCTAssertTrue(file.closures.isEmpty)
    }

    /// Long Road goes east for 1 km and has two sides, 15 m apart. Side streets are at 200 m, 600 m and 1000 m. A second Long Road is 3 km to the north.
    private func town() -> RoadNetwork {
        let plane = LocalPlane(origin: Coordinate(lat: 51.5, lon: 0))
        var net = RoadNetwork(lat: [], lon: [], names: [""], ways: [])
        func street(_ name: String, _ line: [(Double, Double)]) {
            let first = Int32(net.lat.count)
            for (x, y) in line {
                let c = plane.coordinate(Vec(x: x, y: y))
                net.lat.append(Int32(c.lat * 1e6))
                net.lon.append(Int32(c.lon * 1e6))
            }
            net.names.append(name)
            net.ways.append(.init(nodes: line.indices.map { first + Int32($0) }, kind: .street, name: Int32(net.names.count - 1), flags: 0))
        }
        let steps = stride(from: 0.0, through: 1000, by: 100)
        street("Long Road", steps.map { ($0, 0) })
        street("Long Road", steps.map { ($0, 15) })
        street("Long Road", [(0, 3000), (500, 3000)])
        for (i, x) in [200.0, 600, 1000].enumerated() { street("Side \(i + 1)", [(x, 0), (x, -100)]) }
        street("Far Street", [(0, 3000), (0, 3100)])
        return net
    }

    func testPartOfAStreet() throws {
        let net = town()
        func length(_ l: [[Coordinate]]) -> Double { l.reduce(0) { $0 + zip($1, $1.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) } } }
        XCTAssertThrowsError(try net.closed("Long Road")) { XCTAssertEqual($0 as? RoadNetwork.PartFailure, .manyStreets) }
        XCTAssertEqual(length(try net.closed("Long Road", near: "Side 1")), 2000, accuracy: 10)
        XCTAssertEqual(length(try net.closed("Long Road", near: "Far Street")), 500, accuracy: 5)
        // Both sides of the road, 400 m each.
        for sides in [["Side 1", "Side 2"], ["side 2", "Side 1"]] { XCTAssertEqual(length(try net.closed("Long Road", between: sides)), 800, accuracy: 10) }
        XCTAssertThrowsError(try net.closed("Long Road", between: ["Side 1", "Far Street"])) { XCTAssertEqual($0 as? RoadNetwork.PartFailure, .noPart) }
        XCTAssertThrowsError(try net.closed("Long Road", between: ["Side 1", "Nowhere"])) { XCTAssertEqual($0 as? RoadNetwork.PartFailure, .noStreet("Nowhere")) }
    }

    func testStreetWithTwoPlacesNeedsMoreWords() throws {
        var (file, _) = try file()
        file.network = town()
        let bare = street("Long Road"), exact = bare.replacingOccurrences(of: #""reason""#, with: #""near": "Side 1", "reason""#)
        XCTAssertEqual(try file.use(found([bare]), review([bare])).disputed.map(\.street), ["Long Road"])
        XCTAssertTrue(file.closures.isEmpty)
        XCTAssertTrue(try file.use(found([exact]), review([exact])).isClear)
        XCTAssertEqual(file.closures.count, 1)
        // The review must be about the same part.
        file.closures = []
        XCTAssertEqual(try file.use(found([exact]), review([bare])).disputed.count, 1)
    }

    func testClosureNeedsItsPage() {
        XCTAssertThrowsError(try found([street("A", url: "https://other.example")])) { XCTAssertEqual($0 as? ClosureInput.Failure, .noSource) }
        XCTAssertThrowsError(try ClosureInput(data: Data(#"{"checked": "2027-04-01T12:00:00Z", "sources": [], "closed": []}"#.utf8)))
    }

    func testFriendGetsNoClosuresButKnowsTheRace() throws {
        var race = try ExampleRace.race(start: now)
        race.listed = "liege-half"
        race.use(closuresOf: try PreparedRace(data: ExampleRace.prepared().data(), id: "liege-half"))
        let friend = try SharedRace.race(from: SharedRace(race).data())
        XCTAssertEqual(friend.listed, "liege-half")
        XCTAssertTrue(friend.closures.isEmpty)
        XCTAssertNil(friend.listCheck)
    }
}
