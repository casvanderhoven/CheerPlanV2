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
    /// A race that must open, for example after a new plan.
    var open: UUID?
    /// A race from a friend. The supporter first chooses how to use it.
    var received: Race?

    /// Each race has its own file, so a small change writes only that race.
    @ObservationIgnored private let folder = Storage.folder.appending(path: "Races")
    /// Files are written in this order, and never on the main thread.
    @ObservationIgnored private let disk = DispatchQueue(label: "races", qos: .userInitiated)

    init() {
        let files = FileManager.default, old = Storage.folder.appending(path: "races.json")
        if ProcessInfo.processInfo.arguments.contains("-reset") {
            try? files.removeItem(at: old)
            try? files.removeItem(at: folder)
            LockScreenService.end()
            UserDefaults.standard.removeObject(forKey: SettingKey.travel)
            UserDefaults.standard.removeObject(forKey: SettingKey.slow)
        }
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "json" {
            if let data = try? Data(contentsOf: file), let race = try? JSONDecoder().decode(Race.self, from: data) { races.append(race) } else { keepUnreadable(file) }
        }
        defer {
            let ids = Set(races.map(\.id))
            AlertService.clean(keep: ids)
            Task { await PlanEngine.shared.clean(keep: ids) }
        }
        // Until build 4, all races were in one file.
        guard let data = try? Data(contentsOf: old) else { return }
        guard let saved = try? JSONDecoder().decode([Race].self, from: data) else {
            keepUnreadable(old)
            return
        }
        do {
            for race in saved where self.race(race.id) == nil {
                try JSONEncoder().encode(race).write(to: file(race.id), options: .atomic)
                races.append(race)
            }
            try files.removeItem(at: old)
        } catch { importError = t("CheerPlan could not save the races. Check the free space on this iPhone.", "CheerPlan kon de wedstrijden niet bewaren. Controleer de vrije ruimte op deze iPhone.") }
    }

    private func file(_ id: UUID) -> URL { folder.appending(path: "\(id.uuidString).json") }

    /// Keep a file that is not readable, so that no data gets lost.
    private func keepUnreadable(_ file: URL) {
        try? FileManager.default.moveItem(at: file, to: Storage.folder.appending(path: "not-readable-\(Int(Date().timeIntervalSince1970))-\(file.lastPathComponent)"))
        importError = t("A saved race is not readable. CheerPlan kept a copy of the file.", "Een bewaarde wedstrijd is niet leesbaar. CheerPlan heeft een kopie van het bestand bewaard.")
    }

    var sorted: [Race] {
        let today = Calendar.current.startOfDay(for: .now)
        let next = races.filter { $0.start >= today }.sorted { $0.start < $1.start }
        return next + races.filter { $0.start < today }.sorted { $0.start > $1.start }
    }

    func race(_ id: UUID) -> Race? { races.first { $0.id == id } }

    func save(_ race: Race) {
        if let i = races.firstIndex(where: { $0.id == race.id }) {
            if races[i] == race { return }
            races[i] = race
        } else { races.append(race) }
        let file = file(race.id)
        disk.async { [weak self] in
            do { try JSONEncoder().encode(race).write(to: file, options: .atomic) } catch {
                Task { @MainActor in self?.importError = t("CheerPlan could not save the race. Check the free space on this iPhone.", "CheerPlan kon de wedstrijd niet bewaren. Controleer de vrije ruimte op deze iPhone.") }
            }
        }
    }

    /// A start time is a time on the clock at the race, also after a flight to another time zone.
    func adaptToClock() {
        NSTimeZone.resetSystemTimeZone()
        for race in races where race.zone != TimeZone.current.identifier { save(race.inZone(.current)) }
    }

    func delete(_ id: UUID) {
        guard let race = race(id) else { return }
        stopStreets(id)
        races.removeAll { $0.id == id }
        let file = file(id)
        disk.async { try? FileManager.default.removeItem(at: file) }
        // The streets stay until the supporter can no longer undo this.
        offerUndo(t("\(race.name) deleted", "\(race.name) verwijderd"), race)
    }

    // MARK: Undo

    struct Undo {
        let id = UUID()
        let text: String
        let race: Race
    }

    private(set) var undo: Undo?

    func offerUndo(_ text: String, _ race: Race) {
        if let undo { forgetUndo(undo.id) }
        undo = Undo(text: text, race: race)
    }

    func useUndo() {
        guard let undo else { return }
        self.undo = nil
        var race = undo.race
        // Closures and streets that arrived later stay.
        if let now = self.race(race.id) { (race.closures, race.closuresChecked, race.listCheck) = (now.closures, now.closuresChecked, now.listCheck) }
        save(race)
    }

    func forgetUndo(_ id: UUID) {
        guard let old = undo, old.id == id else { return }
        undo = nil
        if race(old.race.id) == nil {
            AlertService.clear(race: old.race.id)
            Task { await PlanEngine.shared.forget(old.race.id) }
        }
    }

    // MARK: Streets

    /// The races for which the streets are on their way.
    private(set) var gettingStreets: Set<UUID> = []
    private(set) var streetsFailed: Set<UUID> = []
    /// Changes when new streets arrive, so that the screens calculate the plan again.
    private(set) var streetVersion: [UUID: Int] = [:]
    @ObservationIgnored private var downloads: [UUID: Task<Void, Never>] = [:]

    /// Gets the streets in the background. The supporter can already use the plan with estimated times.
    func getStreets(_ id: UUID) {
        guard downloads[id] == nil, let race = race(id) else { return }
        gettingStreets.insert(id)
        streetsFailed.remove(id)
        downloads[id] = Task {
            do {
                try await PlanEngine.shared.download(for: race)
                try Task.checkCancellation()
                await improveDraft(id)
                // Official closures can arrive before the streets. Then they have no street name yet.
                if var now = self.race(id), now.closures.contains(where: { $0.official != nil && $0.name.isEmpty }) {
                    let named = await PlanEngine.shared.named(now.closures, now)
                    if self.race(id) == now {
                        now.closures = named
                        save(now)
                    }
                }
                streetVersion[id, default: 0] += 1
            } catch { if !Task.isCancelled { streetsFailed.insert(id) } }
            // After a stop, a new download can already exist.
            if !Task.isCancelled { finishStreets(id) }
        }
    }

    func stopStreets(_ id: UUID) {
        guard let task = downloads[id] else { return }
        task.cancel()
        streetsFailed.insert(id)
        finishStreets(id)
    }

    private func finishStreets(_ id: UUID) {
        downloads[id] = nil
        gettingStreets.remove(id)
    }

    /// Replaces the estimated plan, but never a plan that the supporter changed.
    private func improveDraft(_ id: UUID) async {
        guard let race = race(id), race.draftMode != nil else { return }
        let spots = await PlanEngine.shared.suggest(race)
        guard var now = self.race(id), now.draftMode != nil else { return }
        if !spots.isEmpty { now.spots = spots }
        now.draft = nil
        save(now)
    }

    /// Saves a race with a first plan, and gets the streets if they are not on this iPhone.
    func savePlan(_ race: Race) async {
        var race = race.inZone(.current)
        race.session = nil
        let ready = await PlanEngine.shared.streetState(race) == .ready
        race.spots = ready ? await PlanEngine.shared.suggest(race) : Planner(router: nil).suggest(race)
        race.draft = ready ? nil : .init(mode: race.travel?.modes.first ?? .walk, spots: race.spots)
        save(race)
        if !ready { getStreets(race.id) }
    }

    /// Gets the times of the metro and the train from Apple Maps, for a plan that the supporter changed or that is some time old.
    func updateTransit(_ id: UUID) async {
        // A first plan without streets gets its times together with the streets.
        guard let race = race(id), race.draft == nil, race.session == nil, let spots = await PlanEngine.shared.transitTimes(race) else { return }
        // The plan can change during the lookup.
        guard var now = self.race(id), now.spots == race.spots, now.runners == race.runners, now.start == race.start else { return }
        now.spots = spots
        save(now)
    }

    // MARK: Official closures

    private(set) var checking: Set<UUID> = []
    private(set) var checkFailed: Set<UUID> = []

    /// Road authorities add closures until the day itself. Check more often when the race is close.
    static func needsCheck(_ race: Race) -> Bool {
        let left = race.start.timeIntervalSinceNow
        guard left > -86_400, race.listed != nil || OfficialClosures.covers(race.course) else { return false }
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
            found.add(to: &now)
            if found.failed { checkFailed.insert(id) } else { checkFailed.remove(id) }
            save(now)
        } catch {
            // Only a stop gets here.
        }
    }

    func addExample() async {
        let day = Calendar.current.date(byAdding: .day, value: 14, to: .now) ?? .now
        // The tests need a race that starts soon.
        let soon = ProcessInfo.processInfo.arguments.contains("-race-today")
        let start = soon ? Date.now.addingTimeInterval(3 * 3600) : Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: day) ?? day
        do {
            var race = try ExampleRace.race(start: start)
            try await PlanEngine.shared.useExampleStreets(for: race)
            race.travel = Travel(modes: [.cycle])
            race.zone = TimeZone.current.identifier
            race.spots = await PlanEngine.shared.suggest(race)
            save(race)
            open = race.id
        } catch { importError = t("The example race could not open.", "De voorbeeldwedstrijd kon niet openen.") }
    }

    /// Opens a CheerPlan race file. The result is false when the file is a GPX course.
    func openFile(_ url: URL) -> Bool {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard url.pathExtension.lowercased() == "cheerplan" else { return false }
        do {
            received = try SharedRace.race(from: Data(contentsOf: url))
        } catch SharedRace.Failure.newerVersion {
            importError = t("This race comes from a newer version of CheerPlan. Update the app, then open the file again.", "Deze wedstrijd komt uit een nieuwere versie van CheerPlan. Werk de app bij en open het bestand opnieuw.")
        } catch {
            importError = t("This file is not a CheerPlan race.", "Dit bestand is geen wedstrijd van CheerPlan.")
        }
        return true
    }
}
