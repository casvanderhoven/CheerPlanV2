import CheerPlanKit
import Foundation

/// Keeps the files with official road closures. All races use the same files.
actor ClosureFiles {
    static let shared = ClosureFiles()

    func closures(for race: Race) async throws -> [Closure] {
        let area = OfficialClosures.Area(race), hours = OfficialClosures.hours(of: race)
        var out = try read(try await WebFiles.shared.file(OfficialClosures.planned, in: "Closures"), area, hours)
        // The small file has the closures of this moment, so it is only useful just before the race.
        if race.start.timeIntervalSinceNow < 86_400, let now = try? await WebFiles.shared.file(OfficialClosures.active, in: "Closures") {
            let known = Set(out.compactMap(\.official?.id))
            out += (try? read(now, area, hours).filter { !known.contains($0.official?.id ?? "") }) ?? []
        }
        return out
    }

    private func read(_ file: URL, _ area: OfficialClosures.Area, _ hours: ClosedRange<Date>) throws -> [Closure] {
        do { return try OfficialClosures.read(file, in: area, during: hours) } catch {
            // Download a damaged file again the next time.
            if !(error is CancellationError) { try? FileManager.default.removeItem(at: file) }
            throw error
        }
    }
}
