import Foundation

/// The races that a supporter can choose. The app has a copy, so the list also works without a network connection.
public struct RaceList: Codable, Hashable, Sendable {
    public static let currentVersion = 1

    public struct Entry: Codable, Hashable, Sendable, Identifiable {
        /// Also the name of the file with the course, for example "liege-half-2027".
        public var id: String
        public var name: String
        /// The country code, for example "NL".
        public var country: String
        /// The day of the race, as "2027-04-11".
        public var date: String
        /// The time on the clock at the race, as "10:00". Nil when we do not know it.
        public var time: String?
        public var metres: Double
        /// True when there is a file with the course.
        public var ready: Bool
        /// The year of the course in that file. Before the organiser publishes the new map, it is the course of an earlier year.
        public var courseYear: Int?
        /// The page that gives the date.
        public var source: String?
        /// The time zone of the race, for the times of the closures.
        public var zone: String?

        public init(id: String, name: String, country: String, date: String, time: String? = nil, metres: Double, ready: Bool, courseYear: Int? = nil, source: String? = nil, zone: String? = nil) {
            self.id = id
            self.name = name
            self.country = country
            self.date = date
            self.time = time
            self.metres = metres
            self.ready = ready
            self.courseYear = courseYear
            self.source = source
            self.zone = zone
        }

        /// The start in the time zone of the iPhone, because each time in the app is the time on the clock at the race.
        public func start(in zone: TimeZone = .current) -> Date? {
            let d = date.split(separator: "-").compactMap { Int($0) }, c = (time ?? "10:00").split(separator: ":").compactMap { Int($0) }
            guard d.count == 3, c.count == 2, (1...12).contains(d[1]), (1...31).contains(d[2]), (0..<24).contains(c[0]), (0..<60).contains(c[1]) else { return nil }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            return calendar.date(from: DateComponents(year: d[0], month: d[1], day: d[2], hour: c[0], minute: c[1]))
        }

        /// The year of the course, when it is not the year of the race.
        public var earlierCourse: Int? { ready ? courseYear.flatMap { $0 < (Int(date.prefix(4)) ?? 0) ? $0 : nil } : nil }

        /// The ID becomes a part of a web address and of a file name.
        var isSafe: Bool { !id.isEmpty && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } }
    }

    public var version: Int
    public var races: [Entry]

    public init(races: [Entry]) {
        version = Self.currentVersion
        self.races = races
    }

    public init(data: Data) throws {
        let list = try JSONDecoder().decode(RaceList.self, from: data)
        guard list.version <= Self.currentVersion else { throw PreparedRace.Failure.newerVersion }
        self = list
        races = list.races.filter { $0.isSafe && $0.start() != nil }
    }

    /// The copy that is part of the app.
    public static func bundled() -> RaceList {
        guard let url = Bundle.module.url(forResource: "races", withExtension: "json", subdirectory: "Races"),
              let data = try? Data(contentsOf: url), let list = try? RaceList(data: data) else { return RaceList(races: []) }
        return list
    }

    /// The races from today, with the first one on top. Each word of the search must be in the name or in the country.
    public func coming(_ search: String = "", from now: Date = .now, countryName: (String) -> String = { Locale.current.localizedString(forRegionCode: $0) ?? $0 }) -> [Entry] {
        let today = Calendar.current.startOfDay(for: now)
        func plain(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let words = plain(search).split(separator: " ")
        return races.compactMap { r in r.start().map { (r, $0) } }
            .filter { r, start in
                guard start >= today else { return false }
                let text = plain("\(r.name) \(countryName(r.country)) \(r.country)")
                return words.allSatisfy { text.contains($0) }
            }
            .sorted { ($0.1, $0.0.name) < ($1.1, $1.0.name) }.map(\.0)
    }
}

/// The course, the streets and the closures of one race, prepared one time for all supporters.
public struct PreparedRace: Codable, Sendable {
    public static let currentVersion = 1
    public enum Failure: Error, Equatable { case newerVersion, wrongRace }

    /// A page where the closures come from.
    public struct Source: Codable, Hashable, Sendable {
        public var name: String
        public var url: String

        public init(name: String, url: String) {
            self.name = name
            self.url = url
        }
    }

    public var version: Int
    public var id: String
    public var zone: String?
    public var points: [Coordinate]
    public var network: RoadNetwork?
    public var closures: [Closure]
    /// The last time that somebody looked for closures. Nil: nobody looked yet.
    public var checked: Date?
    public var sources: [Source]

    public init(id: String, zone: String? = nil, course: Course, network: RoadNetwork?, closures: [Closure] = [], checked: Date? = nil, sources: [Source] = []) {
        version = Self.currentVersion
        self.id = id
        self.zone = zone
        points = course.points
        self.network = network
        self.closures = closures
        self.checked = checked
        self.sources = sources
    }

    private struct Version: Decodable { let version: Int }

    public init(data: Data, id: String) throws {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        // A newer file can have another form. Read only its version first.
        guard try d.decode(Version.self, from: data).version <= Self.currentVersion else { throw Failure.newerVersion }
        self = try d.decode(PreparedRace.self, from: data)
        guard self.id == id else { throw Failure.wrongRace }
        // The same closure keeps its ID after an update, and never gets the ID of a closure from another source.
        for i in closures.indices {
            guard let o = closures[i].official else { continue }
            closures[i].official?.id = o.id.hasPrefix(Closure.listPrefix) ? o.id : Closure.listPrefix + o.id
        }
        closures.removeAll { $0.official == nil || $0.lines.allSatisfy { $0.count < 2 } }
    }

    public func data() throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return try e.encode(self)
    }

    public func course() throws -> Course { try Course(points: points) }
}

/// Where the closures in the race file came from, and when somebody checked them.
public struct ClosureCheck: Codable, Hashable, Sendable {
    public var checked: Date?
    public var sources: [PreparedRace.Source]

    public init(checked: Date?, sources: [PreparedRace.Source]) {
        self.checked = checked
        self.sources = sources
    }
}

extension Closure {
    static let listPrefix = "list/"
    /// True for a closure from the file of the race. The other official closures come from the Dutch road authorities.
    public var isFromList: Bool { official?.id.hasPrefix(Self.listPrefix) == true }
}

extension Race {
    /// Uses the closures of a newer race file, and keeps the choices of the supporter.
    public mutating func use(closuresOf file: PreparedRace, in now: TimeZone = .current) {
        var new = file.closures
        // Each time in the app is the time on the clock at the race, also when the supporter is still at home.
        if let there = file.zone.flatMap(TimeZone.init(identifier:)) {
            for i in new.indices {
                guard let o = new[i].official else { continue }
                new[i].official?.from = o.from.sameClock(in: now, from: there)
                new[i].official?.until = o.until?.sameClock(in: now, from: there)
            }
        }
        closures = OfficialClosures.update(closures, with: new, fromList: true)
        listCheck = ClosureCheck(checked: file.checked, sources: file.sources)
    }

    /// False when nobody looked up the closures of this race, so that the supporter must do that.
    public var hasOfficialClosures: Bool { listCheck?.checked != nil || OfficialClosures.covers(course) }
}

/// Closed streets by name, as the first Claude task writes them down from the page of a town or a race.
public struct ClosureInput: Decodable, Sendable {
    public struct Street: Decodable, Hashable, Sendable {
        public var street: String
        public var authority: String
        public var reason: Closure.Reason
        public var from: Date
        public var until: Date?
        public var modes: [TravelMode]?
        /// Two side streets, when only the part between them is closed.
        public var between: [String]?
        /// A street that meets this one, when the area has more streets with this name.
        public var near: String?
        /// The page with this closure, and the words on it that say so.
        public var url: String
        public var quote: String
    }

    public var checked: Date
    public var sources: [PreparedRace.Source]
    public var closed: [Street]

    public init(data: Data) throws {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        self = try d.decode(ClosureInput.self, from: data)
        // A closure without a source is a guess.
        let pages = Set(sources.map(\.url))
        guard !sources.isEmpty, pages.allSatisfy({ $0.hasPrefix("https://") || $0.hasPrefix("http://") }),
              closed.allSatisfy({ pages.contains($0.url) && !$0.quote.trimmingCharacters(in: .whitespaces).isEmpty }) else { throw Failure.noSource }
        guard closed.allSatisfy({ s in s.until.map { $0 > s.from } ?? true }) else { throw Failure.wrongTimes }
    }

    public enum Failure: Error, Equatable { case noSource, noStreets, wrongTimes, oldReview }
}

/// What the second Claude task says about the closures of the first one. It reads the pages itself.
public struct ClosureReview: Decodable, Sendable {
    public struct Doubt: Decodable, Hashable, Sendable {
        public var street: String
        public var why: String
    }

    public var reviewed: Date
    /// Complete copies of the closures that are correct. After a change of one letter, a closure needs a new review.
    public var agreed: [ClosureInput.Street]
    public var doubts: [Doubt]
    /// Streets of an earlier version that are open again, according to the page.
    public var opened: [String]

    public init(data: Data) throws {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        self = try d.decode(ClosureReview.self, from: data)
    }
}

/// What happened to the closures that both tasks looked at.
public struct ClosureReport: Hashable, Sendable {
    /// Closures without the agreement of both tasks. The race file does not have them.
    public var disputed: [ClosureReview.Doubt] = []
    /// Both tasks agree, but the street map has no street with this name.
    public var notOnMap: [String] = []
    /// Closures of an earlier version that stay, because no task says that the street is open again.
    public var kept: [String] = []
    public init() {}

    /// False when a person must look at the result.
    public var isClear: Bool { disputed.isEmpty && notOnMap.isEmpty && kept.isEmpty }
}

extension PreparedRace {
    /// Uses only the closures on which both tasks agree.
    public mutating func use(_ input: ClosureInput, _ review: ClosureReview) throws -> ClosureReport {
        guard let network else { throw ClosureInput.Failure.noStreets }
        guard review.reviewed >= input.checked else { throw ClosureInput.Failure.oldReview }
        func plain(_ s: String) -> String { RoadNetwork.plain(s) }
        var out: [Closure] = [], report = ClosureReport()
        let doubted = Set(review.doubts.map { plain($0.street) })
        for s in input.closed {
            guard review.agreed.contains(s), !doubted.contains(plain(s.street)) else {
                let why = review.doubts.first { plain($0.street) == plain(s.street) }?.why ?? "No review of this version"
                report.disputed.append(.init(street: s.street, why: why))
                continue
            }
            let lines: [[Coordinate]]
            do { lines = try network.closed(s.street, between: s.between, near: s.near) } catch RoadNetwork.PartFailure.noStreet(let name) {
                report.notOnMap.append(name)
                continue
            } catch {
                report.disputed.append(.init(street: s.street, why: error as? RoadNetwork.PartFailure == .manyStreets ? "The area has more than one street with this name. Add \"near\" or \"between\"" : "The side streets do not meet this street"))
                continue
            }
            var c = Closure(name: s.street, lines: lines)
            c.modes = s.modes ?? [.cycle, .drive]
            c.official = .init(id: Closure.listPrefix + s.street.lowercased() + "/" + ISO8601DateFormatter().string(from: s.from), authority: s.authority, reason: s.reason,
                               from: s.from, until: s.until, bothWays: true)
            out.append(c)
        }
        // The second task can find a street that the first one missed. Then the list is not complete.
        let listed = Set(input.closed.map { plain($0.street) })
        report.disputed += review.doubts.filter { !listed.contains(plain($0.street)) }
        // A closure that disappears by accident sends a supporter into a closed street.
        let new = Set(out.map { plain($0.name) }), opened = Set(review.opened.map(plain))
        for c in closures where !new.contains(plain(c.name)) && !opened.contains(plain(c.name)) {
            out.append(c)
            if !report.kept.contains(c.name) { report.kept.append(c.name) }
        }
        closures = out
        checked = input.checked
        sources = input.sources
        return report
    }
}

extension RoadNetwork {
    static func plain(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).trimmingCharacters(in: .whitespaces) }

    /// The lines of a street. Small letters and accents make no difference.
    func lines(like name: String) -> [[Coordinate]] {
        let wanted = Self.plain(name)
        guard !wanted.isEmpty else { return [] }
        let hits = Set(names.indices.filter { Self.plain(names[$0]) == wanted }.map { Int32($0) })
        return ways.filter { hits.contains($0.name) }.map { $0.nodes.map { coordinate(Int($0)) } }
    }

    enum PartFailure: Error, Equatable { case noStreet(String), manyStreets, noPart }

    /// The closed part of a street. A name is not enough when a city has the street two times, or when only one part is closed.
    func closed(_ name: String, between: [String]? = nil, near: String? = nil) throws -> [[Coordinate]] {
        let all = lines(like: name)
        guard let origin = all.first?.first else { throw PartFailure.noStreet(name) }
        let plane = LocalPlane(origin: origin)
        func points(_ other: String) throws -> [Vec] {
            let p = lines(like: other).flatMap { $0 }.map(plane.point)
            if p.isEmpty { throw PartFailure.noStreet(other) }
            return p
        }
        func meets(_ v: Vec, _ others: [Vec]) -> Bool { others.contains { ($0 - v).length < 30 } }

        // Pieces with less than 250 metres between them are one street.
        var streets: [[[Vec]]] = []
        for line in all.map({ $0.map(plane.point) }) {
            let touches = streets.indices.filter { i in streets[i].contains { $0.contains { a in line.contains { ($0 - a).length < 250 } } } }
            var merged = [line]
            for i in touches.reversed() { merged += streets.remove(at: i) }
            streets.append(merged)
        }
        for other in [near].compactMap({ $0 }) + (between ?? []) {
            let p = try points(other)
            streets.removeAll { !$0.contains { $0.contains { meets($0, p) } } }
        }
        guard !streets.isEmpty else { throw PartFailure.noPart }
        guard streets.count == 1 else { throw PartFailure.manyStreets }
        var part = streets[0]
        if let between {
            guard between.count == 2 else { throw PartFailure.noPart }
            part = try Self.part(of: part, from: points(between[0]), to: points(between[1]))
        }
        return part.map { $0.map(plane.coordinate) }
    }

    /// The shortest way along the street from one side street to the other, with both sides of a wide road.
    private static func part(of street: [[Vec]], from: [Vec], to: [Vec]) throws -> [[Vec]] {
        let nodes = street.flatMap { $0 }
        var next = [[(Int, Double)]](repeating: [], count: nodes.count), start = 0
        for line in street {
            for i in line.indices.dropLast() {
                let a = start + i, d = (line[i + 1] - line[i]).length
                next[a].append((a + 1, d))
                next[a + 1].append((a, d))
            }
            start += line.count
        }
        for a in nodes.indices {
            for b in nodes.indices where b > a {
                let d = (nodes[a] - nodes[b]).length
                // Short gaps, for example at a junction of a wide road. They count double, so that the way stays on the street.
                if d < 40 { next[a].append((b, d * 2)); next[b].append((a, d * 2)) }
            }
        }
        func isEnd(_ v: Vec, _ others: [Vec]) -> Bool { others.contains { ($0 - v).length < 30 } }
        var cost = nodes.map { isEnd($0, from) ? 0 : Double.infinity }, before = [Int](repeating: -1, count: nodes.count), done = Set<Int>()
        while let a = cost.indices.filter({ !done.contains($0) && cost[$0].isFinite }).min(by: { cost[$0] < cost[$1] }) {
            done.insert(a)
            for (b, d) in next[a] where cost[a] + d < cost[b] {
                cost[b] = cost[a] + d
                before[b] = a
            }
        }
        guard let end = nodes.indices.filter({ isEnd(nodes[$0], to) && cost[$0].isFinite }).min(by: { cost[$0] < cost[$1] }), cost[end] > 0 else { throw PartFailure.noPart }
        var way = [nodes[end]], i = end
        while before[i] >= 0 { i = before[i]; way.append(nodes[i]) }
        func isInside(_ v: Vec) -> Bool { zip(way, way.dropFirst()).contains { Geometry.nearest(on: $0, $1, to: v).distance < 25 } }
        var out: [[Vec]] = []
        for line in street {
            for (a, b) in zip(line, line.dropFirst()) where isInside(a) && isInside(b) && isInside((a + b) * 0.5) {
                if out.last?.last == a { out[out.count - 1].append(b) } else { out.append([a, b]) }
            }
        }
        guard !out.isEmpty else { throw PartFailure.noPart }
        return out
    }
}
