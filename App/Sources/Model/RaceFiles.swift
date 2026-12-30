import CheerPlanKit
import Foundation

/// The race list, and the file of each race with its course, streets and closures.
enum RaceFiles {
    enum Failure: Error { case noAddress }

    /// The folder on the web with races.json and races/<id>.json. Without an address, the app uses its own copy of the list.
    private static let address: URL? = (Bundle.main.object(forInfoDictionaryKey: "CheerPlanRaceList") as? String).flatMap { $0.hasPrefix("https://") ? URL(string: $0) : nil }
    private static let folder = "Races"
    /// The tests have no address, so they use the example course.
    private static let isTest = ProcessInfo.processInfo.arguments.contains("-test-list")

    /// The last list on this iPhone. It is there immediately.
    static func saved() -> RaceList {
        if isTest { return testList }
        if let address, let data = try? Data(contentsOf: WebFiles.place(address.appending(path: "races.json"), in: folder)), let list = try? RaceList(data: data) { return list }
        return .bundled()
    }

    static func newest() async -> RaceList {
        guard let address, !isTest, (try? await WebFiles.shared.file(address.appending(path: "races.json"), in: folder)) != nil else { return saved() }
        return saved()
    }

    /// With `orSaved`, an earlier copy is good enough when there is no connection.
    static func race(_ id: String, orSaved: Bool) async throws -> PreparedRace {
        if isTest { return try PreparedRace(data: ExampleRace.prepared().data(), id: id) }
        guard let url = address?.appending(path: "races/\(id).json") else { throw Failure.noAddress }
        let file: URL
        do { file = try await WebFiles.shared.file(url, in: folder) } catch {
            file = WebFiles.place(url, in: folder)
            guard orSaved, FileManager.default.fileExists(atPath: file.path) else { throw error }
        }
        return try PreparedRace(data: Data(contentsOf: file), id: id)
    }

    private static var testList: RaceList {
        let day = Date.now.addingTimeInterval(14 * 86_400).formatted(.iso8601.year().month().day())
        return RaceList(races: [.init(id: "liege-half", name: "Liège half marathon", country: "BE", date: day, time: "10:00", metres: 21_400, ready: true)] + RaceList.bundled().races)
    }
}
