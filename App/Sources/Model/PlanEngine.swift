import CheerPlanKit
import Foundation

/// Does all route calculations away from the main thread, and keeps the street data of each race.
actor PlanEngine {
    static let shared = PlanEngine()

    private struct GraphKey: Hashable {
        let course: Course, closures: [Closure], rules: CourseRules
    }

    private var networks: [UUID: RoadNetwork] = [:]
    private var graphs: [UUID: (key: GraphKey, graph: RoadGraph)] = [:]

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

    func download(for race: Race) async throws {
        try keep(await StreetDownload.network(for: race.course, home: race.home?.coordinate), for: race.id)
    }

    private func keep(_ network: RoadNetwork, for id: UUID) throws {
        networks[id] = network
        graphs[id] = nil
        try JSONEncoder().encode(network).write(to: Self.file(id), options: .atomic)
    }

    func forget(_ id: UUID) {
        networks[id] = nil
        graphs[id] = nil
        try? FileManager.default.removeItem(at: Self.file(id))
    }

    private func graph(_ race: Race) -> RoadGraph? {
        let key = GraphKey(course: race.course, closures: race.closures, rules: race.rules)
        if let known = graphs[race.id], known.key == key { return known.graph }
        guard let n = network(race.id) else { return nil }
        let g = RoadGraph(network: n, course: race.course, closures: race.closures, rules: race.rules)
        graphs[race.id] = (key, g)
        return g
    }

    private func planner(_ race: Race) -> Planner { Planner(router: graph(race).map(Router.init)) }

    func check(_ race: Race) -> [LegCheck] { planner(race).check(race) }
    func suggest(_ race: Race, mode: TravelMode) -> [Spot] { planner(race).suggest(race, mode: mode) }
    func repairs(_ race: Race, index: Int) -> [Repair] { planner(race).repairs(race, index: index) }

    func route(_ race: Race, from: Coordinate, to: Coordinate, mode: TravelMode, car: Coordinate?) -> Route? {
        guard let g = graph(race) else { return .estimate(from: from, to: to, mode: mode) }
        return Router(graph: g).route(from: from, to: to, mode: mode, car: car)
    }

    func road(_ race: Race, near c: Coordinate, within: Double = 60) -> RoadGraph.Road? { graph(race)?.road(near: c, within: within) }
    func streetNames(_ race: Race) -> [String] { graph(race)?.streetNames ?? [] }
    func lines(_ race: Race, named: String) -> [[Coordinate]] { graph(race)?.lines(named: named) ?? [] }

    /// The official closures around this race, with the name of the street on our map.
    func officialClosures(_ race: Race) async throws -> [Closure] {
        let found = try await ClosureFiles.shared.closures(for: race), g = graph(race)
        return found.map { c in
            var c = c
            if let line = c.lines.first, !line.isEmpty { c.name = g?.streetName(near: line[line.count / 2], within: 25) ?? "" }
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
