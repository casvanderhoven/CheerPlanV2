import Foundation

/// The file that a supporter sends to a friend. It never contains the start place or the race day progress.
public struct SharedRace: Codable, Sendable {
    public static let currentVersion = 2
    public enum Failure: Error, Equatable { case newerVersion, notReadable }

    public var version: Int
    public var race: Race

    public init(_ race: Race) {
        // An older app cannot read a trip by metro or train. It then asks for an update.
        version = race.spots.contains { $0.mode == .transit } ? 2 : 1
        var copy = race
        copy.home = nil
        copy.session = nil
        copy.closuresChecked = nil
        copy.draft = nil
        copy.travel = nil
        copy.reminder = nil
        copy.listCheck = nil
        copy.rules.slow = nil
        // The typed travel time of the first trip contains the start place.
        for i in copy.spots.indices { copy.spots[i].own = nil }
        if copy.zone == nil { copy.zone = TimeZone.current.identifier }
        // The area of the official closures shows about where the start place is. The other phone gets its own copy.
        copy.closures.removeAll { $0.official != nil }
        self.race = copy
    }

    public func data() throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return try e.encode(self)
    }

    /// The received race gets a new identity, so that it cannot replace a race on this phone.
    public static func race(from data: Data) throws -> Race {
        struct Head: Decodable { let version: Int }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        guard let head = try? d.decode(Head.self, from: data) else { throw Failure.notReadable }
        if head.version > currentVersion { throw Failure.newerVersion }
        guard var race = try? d.decode(SharedRace.self, from: data).race, race.course.points.count > 1,
              race.course.points.count == race.course.cumulative.count, !race.runners.isEmpty else { throw Failure.notReadable }
        race.id = UUID()
        race.home = nil
        race.session = nil
        return race.inZone(.current)
    }

    /// A message for friends without the app. Each spot has a link that opens a map in a browser.
    public static func message(_ race: Race, unit: DistanceUnit, day: (Date) -> String, time: (Date) -> String) -> String {
        var out = [t("See \(race.runnerNames) run: \(race.name)", "Moedig \(race.runnerNames) aan: \(race.name)"), "\(day(race.start)), start \(time(race.start))", ""]
        for s in race.spots {
            let c = race.course.coordinate(at: s.metres), locale = Locale(identifier: "en_US_POSIX")
            let at = String(format: "%.5f,%.5f", locale: locale, c.lat, c.lon)
            out.append("\(time(race.firstArrival(at: s.metres)))  \(Words.mark(s.metres, of: race.course, unit: unit))")
            out.append("https://maps.apple.com/?ll=\(at)&q=\(at)")
        }
        return out.joined(separator: "\n")
    }
}

/// A complete race with streets, so that a new user can try the app immediately.
public enum ExampleRace {
    public static func network() throws -> RoadNetwork {
        try JSONDecoder().decode(RoadNetwork.self, from: load("liege-streets", "json"))
    }

    public static func race(start: Date) throws -> Race {
        let gpx = try GPXFile(data: load("liege-half", "gpx"))
        return Race(name: t("Example: Liège half marathon", "Voorbeeld: halve marathon van Luik"), start: start, course: gpx.course,
                    runners: [Runner(name: "Noor", finishSeconds: 7200)],
                    home: Place(name: "Herstal station", coordinate: Coordinate(lat: 50.660752, lon: 5.622839)))
    }

    /// Only for the tests of the app, which cannot choose a file.
    public static var courseFile: URL? { Bundle.module.url(forResource: "liege-half", withExtension: "gpx", subdirectory: "Example") }

    /// The example as a file of the race list. Only for the tests.
    public static func prepared() throws -> PreparedRace {
        let course = try GPXFile(data: load("liege-half", "gpx")).course
        var c = Closure(name: "Rue Hors-Château", lines: [[course.coordinate(at: 9_000), course.coordinate(at: 9_200)]])
        c.official = .init(id: "example-1", authority: "Ville de Liège", reason: .event, from: .distantPast, until: nil, bothWays: true)
        return PreparedRace(id: "liege-half", course: course, network: try network(), closures: [c], checked: .now, sources: [.init(name: "Ville de Liège", url: "https://www.liege.be")])
    }

    private static func load(_ name: String, _ type: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: type, subdirectory: "Example") else { throw CocoaError(.fileNoSuchFile) }
        return try Data(contentsOf: url)
    }
}
