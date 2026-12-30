import XCTest
@testable import CheerPlanKit

final class RaceListTests: XCTestCase {
    private let list = RaceList(races: [
        .init(id: "b", name: "NN Marathon Rotterdam", country: "NL", date: "2027-04-11", time: "10:00", metres: 42_195, ready: true),
        .init(id: "a", name: "Semi-marathon de Liège", country: "BE", date: "2027-03-01", metres: 21_097, ready: false),
        .init(id: "old", name: "Old race", country: "NL", date: "2026-03-01", metres: 10_000, ready: true)
    ])
    private let now = ISO8601DateFormatter().date(from: "2026-12-30T12:00:00Z")!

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

    func testClosuresByStreetName() throws {
        var file = try ExampleRace.prepared()
        let name = try XCTUnwrap(file.network?.names.first { $0.contains("é") && $0.hasPrefix("Rue") })
        let input = """
        {"checked": "2027-04-01T12:00:00Z", "sources": [{"name": "Town", "url": "https://example.com"}],
         "closed": [{"street": "\(name.uppercased().replacingOccurrences(of: "É", with: "E"))", "authority": "Town", "reason": "event", "from": "2027-04-11T06:00:00Z"},
                    {"street": "Nowhere Street", "authority": "Town", "reason": "event", "from": "2027-04-11T06:00:00Z"}]}
        """
        XCTAssertEqual(try file.use(ClosureInput(data: Data(input.utf8))), ["Nowhere Street"])
        XCTAssertEqual(file.closures.count, 1)
        XCTAssertFalse(file.closures[0].closes(.walk))
        XCTAssertTrue(file.closures[0].closes(.drive))
        let noSource = Data(#"{"checked": "2027-04-01T12:00:00Z", "sources": [], "closed": []}"#.utf8)
        XCTAssertThrowsError(try ClosureInput(data: noSource))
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
