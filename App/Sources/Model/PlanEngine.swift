import CheerPlanKit
import Foundation

/// Does all route calculations away from the main thread, and keeps the street data of each race.
actor PlanEngine {
    static let shared = PlanEngine()

    private struct GraphKey: Hashable {
        let course: Course, closures: [Closure], rules: CourseRules
    }

    private var networks: [UUID: RoadNetwork] = [:]
    private var graphs: [UUID: (key: GraphKey, graph: RoadGraph, memory: RouteMemory)] = [:]

    private static func file(_ id: UUID) -> URL { Storage.folder.appending(path: "streets-\(id.uuidString).json") }

    enum Streets { case ready, missing, missingAtHome }

    /// The start place can be outside the streets that are on this iPhone.
    func streetState(_ race: Race) -> Streets {
        guard let n = network(race.id) else { return .missing }
        guard let home = race.home, !n.covers(home.coordinate) else { return .ready }
        return .missingAtHome
    }

    private func network(_ id: UUID) -> RoadNetwork? {
        if let n = networks[id] { return n }
        guard let data = try? Data(contentsOf: Self.file(id)), let n = try? JSONDecoder().decode(RoadNetwork.self, from: data) else { return nil }
        networks[id] = n
        return n
    }

    func useExampleStreets(for race: Race) throws { try keep(ExampleRace.network(), for: race.id) }

    func use(_ network: RoadNetwork, for race: Race) throws { try keep(network, for: race.id) }

    func download(for race: Race) async throws {
        // The race list has the streets around the course. The street service is only necessary for a start place outside that area.
        if let listed = race.listed, let network = try? await RaceFiles.race(listed, orSaved: true).network, race.home.map({ network.covers($0.coordinate) }) ?? true {
            try Task.checkCancellation()
            return try keep(network, for: race.id)
        }
        let network = try await StreetDownload.network(for: race.course, home: race.home?.coordinate)
        try Task.checkCancellation()
        try keep(network, for: race.id)
    }

    private func keep(_ network: RoadNetwork, for id: UUID) throws {
        networks[id] = network
        graphs[id] = nil
        try JSONEncoder().encode(network).write(to: Self.file(id), options: .atomic)
    }

    /// Removes the streets of races that no longer exist.
    func clean(keep: Set<UUID>) {
        let all = (try? FileManager.default.contentsOfDirectory(at: Storage.folder, includingPropertiesForKeys: nil)) ?? []
        let names = Set(keep.map { Self.file($0).lastPathComponent })
        for f in all where f.lastPathComponent.hasPrefix("streets-") && !names.contains(f.lastPathComponent) { try? FileManager.default.removeItem(at: f) }
    }

    func forget(_ id: UUID) {
        networks[id] = nil
        graphs[id] = nil
        try? FileManager.default.removeItem(at: Self.file(id))
    }

    private func graph(_ race: Race) -> RoadGraph? { streets(race)?.graph }

    private func streets(_ race: Race) -> (graph: RoadGraph, memory: RouteMemory)? {
        let key = GraphKey(course: race.course, closures: race.closures, rules: race.rules)
        if let known = graphs[race.id], known.key == key { return (known.graph, known.memory) }
        guard let n = network(race.id) else { return nil }
        let g = RoadGraph(network: n, course: race.course, closures: race.closures, rules: race.rules)
        // The memory belongs to these streets and closures. Another graph starts with an empty one.
        let memory = RouteMemory()
        graphs[race.id] = (key, g, memory)
        return (g, memory)
    }

    private func planner(_ race: Race) -> Planner { streets(race).map { Planner(router: Router(graph: $0.graph), memory: $0.memory) } ?? Planner(router: nil) }

    func check(_ race: Race) -> [LegCheck] { planner(race).check(race) }
    func adding(_ metres: Double, to race: Race) -> PlanChange { planner(race).adding(metres, to: race) }
    func moving(_ i: Int, to metres: Double, in race: Race) -> PlanChange? { planner(race).moving(i, to: metres, in: race) }
    func staying(at i: Int, in race: Race) -> PlanChange? { planner(race).staying(at: i, in: race) }
    func reachable(_ race: Race, from: Coordinate, at now: Date) -> (index: Int, leg: LegCheck)? { planner(race).reachable(race, from: from, at: now) }

    /// The plan with the times of Apple Maps for the metro and the train. Without a connection, the plan has estimates.
    func suggest(_ race: Race) async -> [Spot] {
        guard race.travel?.modes.contains(.transit) == true else { return planner(race).suggest(race) }
        var known: [Spot.OwnTime] = []
        // A real time can change the best plan, and the new plan can have other trips. A few rounds are enough in practice.
        for _ in 0..<5 {
            let trips = planner(race).transitTrips(race, spots: planner(race).suggest(race, known: known, looksUp: true))
            if trips.isEmpty { break }
            let new = await times(trips, race)
            known += new
            if new.count < trips.count { break }
        }
        return planner(race).suggest(race, known: known)
    }

    /// New times for the trips by metro and train of a plan. Nil when nothing changes.
    func transitTimes(_ race: Race) async -> [Spot]? {
        let trips = planner(race).transitTrips(race, spots: race.spots)
        guard !trips.isEmpty else { return nil }
        let new = await times(trips, race)
        guard !new.isEmpty else { return nil }
        var spots = race.spots
        for i in spots.indices where spots[i].mode == .transit {
            guard let from = i > 0 ? race.course.coordinate(at: spots[i - 1].metres) : race.home?.coordinate else { continue }
            if let own = new.first(where: { $0.fits(from, race.course.coordinate(at: spots[i].metres)) }) { spots[i].own = own }
        }
        return spots
    }

    private func times(_ trips: [Planner.TransitTrip], _ race: Race) async -> [Spot.OwnTime] {
        await withTaskGroup(of: Spot.OwnTime?.self) { group in
            for trip in trips { group.addTask { await TransitTimes.shared.trip(from: trip.from, to: trip.to, at: trip.at, arrives: trip.arrives, in: race) } }
            return await group.reduce(into: []) { if let own = $1 { $0.append(own) } }
        }
    }

    func repairs(_ race: Race, index: Int) -> [Repair] { planner(race).repairs(race, index: index) }

    func route(_ race: Race, from: Coordinate, to: Coordinate, mode: TravelMode, car: Coordinate?) -> Route? {
        guard mode != .transit, let g = graph(race) else { return .estimate(from: from, to: to, mode: mode) }
        return Router(graph: g).route(from: from, to: to, mode: mode, car: car)
    }

    func road(_ race: Race, near c: Coordinate, within: Double = 60) -> RoadGraph.Road? { graph(race)?.road(near: c, within: within) }
    func streetNames(_ race: Race) -> [String] { graph(race)?.streetNames ?? [] }
    func lines(_ race: Race, named: String) -> [[Coordinate]] { graph(race)?.lines(named: named) ?? [] }

    /// New closures from the race list and from the Dutch road authorities. A nil part did not arrive.
    struct NewClosures: Sendable {
        var list: PreparedRace?
        var dutch: [Closure]?
        var failed = false

        func add(to race: inout Race) {
            if let list { race.use(closuresOf: list) }
            if let dutch { race.closures = OfficialClosures.update(race.closures, with: dutch) }
            if !failed { race.closuresChecked = .now }
        }
    }

    func officialClosures(_ race: Race) async throws -> NewClosures {
        var out = NewClosures()
        if let listed = race.listed {
            do { out.list = try await RaceFiles.race(listed, orSaved: false) } catch { out.failed = true }
        }
        if OfficialClosures.covers(race.course) {
            // The closures get the name of the street on our map.
            do { out.dutch = named(try await ClosureFiles.shared.closures(for: race), race) } catch { out.failed = true }
        }
        try Task.checkCancellation()
        return out
    }

    func named(_ closures: [Closure], _ race: Race) -> [Closure] {
        guard let g = graph(race) else { return closures }
        return closures.map { c in
            var c = c
            if c.official != nil, c.name.isEmpty, let line = c.lines.first, !line.isEmpty { c.name = g.streetName(near: line[line.count / 2], within: 25) ?? "" }
            return c
        }
    }

    /// The street next to each spot, so that the plan shows a real place.
    func streets(_ race: Race) -> [UUID: String] {
        guard let g = graph(race) else { return [:] }
        return Dictionary(uniqueKeysWithValues: race.spots.map { s in
            (s.id, g.streetName(near: race.course.coordinate(at: s.metres)) ?? "")
        })
    }
}
