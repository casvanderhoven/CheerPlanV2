import XCTest
@testable import CheerPlanKit

/// A small file with the same structure as the files of NDW.
private let sample = "H4sIAAAAAAAC/+2bX2/iOBDAv0qUh7unliT8KeUgK+DYFi1LTpDd3t3LynUMtZTEyA7d5tvf2Ekg0KrttWlVWEs8zNgzk8EZ/zKJku6nuyg0bgkXlMU90z61TIPEmAU0XvbMb/7nk7b5ye1GuBMRIdCSDFmcIBoTboBjLDoR7pmRmSuCJj1TFFrIYC4sNJBxId8J2jPvTBV3hdKQocDtgrMMsEYJpGLQoGfOLXNveEYw44EB/p0kXRE4GMzOwN3jQ8Q5hQR/otTjExSTrygGNSJxYqpoA8+//NEfmNt/6xTh2Zpj4nZxLk1RpLRbFK6J2EhGiOSixKHpXkBcCEyM38XJJeEJW5L4mgl8Y/yGotUfBidLyrq13NHdSEKJ5aPUyglIGexoQJM0P6yS5wlK1sINyAJWPhik3/Nxn0ZkviI4j1+2LXkXVnRBsVpFOclgFVAYgjVPpIHrWE7rxDo/sVq+1ehYFvz+lXHvGW6dR3Gw72q37rsWZuUsH8iptvvvpYbRWpCS6MM5d1fr65Di0S2sf+aznSrpmReUYF43C8KhrkmpdGCuM05kKSOeDtJxHJA7EkxyDwG1IS2KCEXdB+N442RQ6dMzrT3bvYNMwBzxInBuu4xCOT5POOw0Q3Ahy6FnXl3MjXYjt1kxMaEicZv2actontYNKVi2FC27WyubZNpO0HysSGpPfej/5Ot3b9HyM8CiVUgR6N5KBYxQHKCE8TRf9v155cWf2pzqxOHt/DBkYs2JyII+zz3fRbuUqBodg75Gh0bHAaKjIIZRcESj4/3QMfp7qLGhsaE7jnfDxoLx7+SG4pCIK5rcDG8QRzghHJKmWHgLVaiZwTd5R+PCzuKwm3A6J/yWYsmPPYvscE8Hfj52oF68RV6OUAJgIHacRD8M2U8SVICy3dEH77PsKu+zvOnoqv+Pht6BQ0/W3FfYrwmJ5Q77lfolR/HOyeBXV4rumSoBjVPpA53xl5HGjO6tDhExDUWVRoaYplKax9dfqdN4TXEKcqmpKp3dKnsqaSVx9l5dU71KmE282Uw3TZpmx0Kz1pHSLGRcBjw2ljWqbsx+eF80zTTNDpFmrQxgGc3OlHJ2VLd/lcKlyifljkaGRoZGhr6d+3iPyJtVNkjT8cWlr1n3BOts326/jHV1y7eaj7AuT+kvKEwWqOWWQb1FPrDJoLGbwa4VuJE4uO/U9K16yalss1mebYjnJdJ8SSKtN0ik9ZJEzv5HIvoy9IrLUFtdedrZZehcKee6c30F9VuVPuLr+6OZpv4j1LctSf0nOlxNCE2Ij0OIs0r7Qm80/VMT4rG+sF0mxKnt1N+UEiy5IfxX4kOOBMUH9dqXrenwCjq0q6TD577uHvTzsYPDilO8Suoc6ccr7w2V82pvSqb6JSpNFf2C+kejCuws8oYvZ9bKn97WHvi+1/0POF0F3Bs8AAA="

final class OfficialClosureTests: XCTestCase {
    private let race: Race = {
        let c = try! Course(points: [Coordinate(lat: 51.6, lon: 5.3), Coordinate(lat: 51.61, lon: 5.31)])
        // 6 September 2026, 10:00 in Amsterdam.
        return Race(name: "Den Bosch", start: Date(timeIntervalSince1970: 1_788_681_600), course: c, runners: [Runner(name: "Noor", finishSeconds: 7200)])
    }()

    private func file(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gz")
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func read(_ race: Race) throws -> [Closure] {
        try OfficialClosures.read(file(XCTUnwrap(Data(base64Encoded: sample))), in: .init(race), during: OfficialClosures.hours(of: race))
    }

    func testReadsOnlyClosuresHereAndOnRaceDay() throws {
        let all = try read(race), by = Dictionary(uniqueKeysWithValues: all.map { ($0.official!.id, $0) })
        XCTAssertEqual(by.keys.sorted(), ["BIKE", "BIKE_OK", "BOTH_AB", "NOEND", "ONEWAY"])
        XCTAssertEqual(by["BOTH_AB"]?.official?.bothWays, true)
        XCTAssertEqual(by["BOTH_AB"]?.official?.authority, "Gemeente 's-Hertogenbosch & regio")
        XCTAssertEqual(by["BOTH_AB"]?.official?.reason, .event)
        XCTAssertEqual(by["ONEWAY"]?.official?.bothWays, false)
        XCTAssertEqual(by["ONEWAY"]?.official?.reason, .roadworks)
        XCTAssertEqual(by["BIKE"]?.modes, [.cycle])
        XCTAssertEqual(by["BIKE_OK"]?.modes, [.drive])
        XCTAssertEqual(by["BOTH_AB"].map { c in TravelMode.allCases.map(c.closes) }, [false, true, true])
        XCTAssertNil(by["NOEND"]?.official?.until)
        XCTAssertEqual(by["BOTH_AB"]?.lines.first?.first, Coordinate(lat: 51.6, lon: 5.3))
    }

    func testAClosureAtNightCountsForAnEveningRace() throws {
        var r = race
        r.start = race.start.addingTimeInterval(9 * 3600)
        let night = try read(r).first { $0.official?.id == "NIGHT" }
        XCTAssertEqual(night?.official?.from, OfficialClosures.date("2026-09-06T18:00:00Z"))
    }

    func testADamagedDownloadIsAnError() throws {
        let data = try XCTUnwrap(Data(base64Encoded: sample))
        XCTAssertThrowsError(try OfficialClosures.read(file(data.prefix(data.count / 2)), in: .init(race), during: OfficialClosures.hours(of: race)))
        XCTAssertThrowsError(try OfficialClosures.read(file(Data("<html>".utf8)), in: .init(race), during: OfficialClosures.hours(of: race)))
    }

    func testDates() {
        XCTAssertEqual(OfficialClosures.date("2026-12-16T07:03:22.439459Z")?.timeIntervalSince1970, 1_797_404_602)
        XCTAssertEqual(OfficialClosures.date("2026-09-06T06:00:00+02:00"), OfficialClosures.date("2026-09-06T04:00:00Z"))
        XCTAssertEqual(OfficialClosures.date("2024-02-29T00:00:00Z")?.timeIntervalSince1970, 1_709_164_800)
        XCTAssertNil(OfficialClosures.date("soon"))
    }

    func testAnUpdateKeepsTheChoicesOfTheSupporter() throws {
        var old = try read(race)
        old[0].official?.reopened = true
        old.append(Closure(name: "My closure", lines: [[race.course.points[0], race.course.points[1]]]))
        let new = OfficialClosures.update(old, with: try read(race))
        XCTAssertEqual(new.count, old.count)
        XCTAssertEqual(new.first?.name, "My closure")
        XCTAssertEqual(new.filter(\.isOpen).map { $0.official?.id }, [old[0].official?.id])
        var r = race
        r.closures = new
        XCTAssertEqual(SharedRace(r).race.closures.map(\.name), ["My closure"])
        XCTAssertEqual(try JSONDecoder().decode(Race.self, from: JSONEncoder().encode(r)).closures, new)
    }

    func testOnlyRacesInTheNetherlands() throws {
        func covers(_ lat: Double, _ lon: Double) throws -> Bool {
            OfficialClosures.covers(try Course(points: [Coordinate(lat: lat, lon: lon), Coordinate(lat: lat + 0.004, lon: lon)]))
        }
        // Amsterdam, Rotterdam, Maastricht, Groningen, Enschede, Terneuzen, Middelburg, Leiden, Texel
        for (a, b) in [(52.37, 4.89), (51.92, 4.48), (50.85, 5.69), (53.22, 6.57), (52.22, 6.89), (51.33, 3.83), (51.50, 3.61), (52.16, 4.49), (53.05, 4.80)] {
            XCTAssertTrue(try covers(a, b), "\(a), \(b)")
        }
        // Antwerp, Liège, Aachen, Ghent, Bruges, Düsseldorf, Hasselt
        for (a, b) in [(51.22, 4.40), (50.64, 5.57), (50.77, 6.09), (51.05, 3.72), (51.21, 3.22), (51.23, 6.78), (50.93, 5.34)] {
            XCTAssertFalse(try covers(a, b), "\(a), \(b)")
        }
    }

    // MARK: Routes

    private func route(_ line: [Coordinate], both: Bool, modes: [TravelMode] = [.cycle, .drive], opened: Bool = false, back: Bool = false, by mode: TravelMode) -> Double? {
        var c = Closure(name: "", lines: [line])
        c.modes = modes
        c.official = .init(id: "1", authority: "", reason: .event, from: .distantPast, until: nil, bothWays: both, reopened: opened)
        let g = RoadGraph(network: gridNetwork(), course: try! Course(points: [at(1000, -100), at(1000, 2100)]), closures: [c])
        let a = at(200, 500), b = at(600, 500)
        return Router(graph: g).route(from: back ? b : a, to: back ? a : b, mode: mode)?.length
    }

    func testRoutesObeyOfficialClosures() throws {
        // The line is 8 m from the street on our map and starts in the middle of a street.
        let line = [at(340, 508), at(480, 508)]
        XCTAssertEqual(try XCTUnwrap(route(line, both: true, by: .cycle)), 600, accuracy: 15)
        XCTAssertEqual(try XCTUnwrap(route(line, both: true, by: .walk)), 400, accuracy: 15)
        XCTAssertEqual(try XCTUnwrap(route(line, both: true, modes: [.drive], by: .cycle)), 400, accuracy: 15)
        XCTAssertEqual(try XCTUnwrap(route(line, both: true, opened: true, by: .cycle)), 400, accuracy: 15)
        // Closed in one direction only.
        XCTAssertEqual(try XCTUnwrap(route(line, both: false, by: .cycle)), 600, accuracy: 15)
        XCTAssertEqual(try XCTUnwrap(route(line, both: false, back: true, by: .cycle)), 400, accuracy: 15)
        // A closure of a street that only crosses, or that ends at the junction, does not close this street.
        XCTAssertEqual(try XCTUnwrap(route([at(400, 300), at(400, 700)], both: true, by: .cycle)), 400, accuracy: 15)
        XCTAssertEqual(try XCTUnwrap(route([at(600, 500), at(900, 500)], both: true, by: .cycle)), 400, accuracy: 15)
    }
}

/// Reads the real files. It runs only when CHEERPLAN_NDW is the folder with the files.
final class RealClosureTests: XCTestCase {
    func testRealFiles() throws {
        guard let folder = ProcessInfo.processInfo.environment["CHEERPLAN_NDW"] else { throw XCTSkip("No files") }
        let places = [("Amsterdam", 52.37, 4.89), ("Rotterdam", 51.92, 4.48), ("Leiden", 52.16, 4.49), ("Eindhoven", 51.44, 5.48), ("Den Bosch", 51.69, 5.30)]
        for (name, lat, lon) in places {
            let c = try Course(points: [Coordinate(lat: lat - 0.03, lon: lon - 0.04), Coordinate(lat: lat + 0.03, lon: lon + 0.04)])
            for days in [2.0, 30] {
                let race = Race(name: name, start: Date().addingTimeInterval(days * 86_400), course: c, runners: [Runner(name: "Noor", finishSeconds: 14_400)])
                for file in ["planningsfeed_wegwerkzaamheden_en_evenementen", "tijdelijke_verkeersmaatregelen_afsluitingen"] {
                    let t = Date()
                    let all = try OfficialClosures.read(URL(fileURLWithPath: folder).appendingPathComponent(file + ".xml.gz"), in: .init(race), during: OfficialClosures.hours(of: race))
                    print("NDW", name, "in", Int(days), "days:", file.prefix(12), all.count, "closures,", String(format: "%.2f s", Date().timeIntervalSince(t)))
                    for c in all.prefix(3) { print("NDW   ", c.official!, c.modes ?? [], c.lines[0].count, "points") }
                }
            }
        }
    }
}
