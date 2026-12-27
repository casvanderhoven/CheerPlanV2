import CheerPlanKit
import Foundation
import Observation

enum Storage {
    static let folder: URL = {
        let url = URL.applicationSupportDirectory.appending(path: "CheerPlan")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
}

@MainActor @Observable
final class RaceStore {
    private(set) var races: [Race] = []
    var importError: String?
    /// A race that must open, for example after an import.
    var open: UUID?

    @ObservationIgnored private let file = Storage.folder.appending(path: "races.json")

    init() {
        if ProcessInfo.processInfo.arguments.contains("-reset") {
            try? FileManager.default.removeItem(at: file)
            LockScreenService.end()
        }
        guard let data = try? Data(contentsOf: file) else { return }
        if let saved = try? JSONDecoder().decode([Race].self, from: data) { races = saved } else {
            // Keep a file that is not readable, so that no data gets lost.
            try? FileManager.default.moveItem(at: file, to: Storage.folder.appending(path: "races-not-readable-\(Int(Date().timeIntervalSince1970)).json"))
            importError = "The saved races are not readable. CheerPlan kept a copy of the file."
        }
    }

    var sorted: [Race] {
        let today = Calendar.current.startOfDay(for: .now)
        let next = races.filter { $0.start >= today }.sorted { $0.start < $1.start }
        return next + races.filter { $0.start < today }.sorted { $0.start > $1.start }
    }

    func race(_ id: UUID) -> Race? { races.first { $0.id == id } }

    func save(_ race: Race) {
        if let i = races.firstIndex(where: { $0.id == race.id }) { races[i] = race } else { races.append(race) }
        write()
    }

    func delete(_ id: UUID) {
        races.removeAll { $0.id == id }
        write()
        Task { await PlanEngine.shared.forget(id) }
    }

    private func write() {
        do { try JSONEncoder().encode(races).write(to: file, options: .atomic) } catch {
            importError = "CheerPlan could not save the race. Check the free space on this iPhone."
        }
    }

    // MARK: Official closures

    private(set) var checking: Set<UUID> = []
    private(set) var checkFailed: Set<UUID> = []

    /// Road authorities add closures until the day itself. Check more often when the race is close.
    static func needsCheck(_ race: Race) -> Bool {
        let left = race.start.timeIntervalSinceNow
        guard left > -86_400, OfficialClosures.covers(race.course) else { return false }
        return -(race.closuresChecked ?? .distantPast).timeIntervalSinceNow > (left < 2 * 86_400 ? 3 * 3600 : 86_400)
    }

    func checkClosures(_ id: UUID) async {
        guard let race = race(id), !checking.contains(id) else { return }
        checking.insert(id)
        defer { checking.remove(id) }
        do {
            let found = try await PlanEngine.shared.officialClosures(race)
            // The race can change during the download.
            guard var now = self.race(id) else { return }
            now.closures = OfficialClosures.update(now.closures, with: found)
            now.closuresChecked = .now
            checkFailed.remove(id)
            save(now)
        } catch is CancellationError {} catch { checkFailed.insert(id) }
    }

    func addExample() async {
        let day = Calendar.current.date(byAdding: .day, value: 14, to: .now) ?? .now
        let start = Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: day) ?? day
        do {
            var race = try ExampleRace.race(start: start)
            try await PlanEngine.shared.useExampleStreets(for: race)
            race.spots = await PlanEngine.shared.suggest(race, mode: .cycle)
            save(race)
            open = race.id
        } catch { importError = "The example race could not open." }
    }

    /// Opens a CheerPlan race file. The result is false when the file is a GPX course.
    func openFile(_ url: URL) -> Bool {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard url.pathExtension.lowercased() == "cheerplan" else { return false }
        do {
            let race = try SharedRace.race(from: Data(contentsOf: url))
            save(race)
            open = race.id
        } catch SharedRace.Failure.newerVersion {
            importError = "This race comes from a newer version of CheerPlan. Update the app, then open the file again."
        } catch {
            importError = "This file is not a CheerPlan race."
        }
        return true
    }
}
