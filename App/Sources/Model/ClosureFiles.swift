import CheerPlanKit
import Foundation

/// Keeps the files with official road closures. All races use the same files.
actor ClosureFiles {
    static let shared = ClosureFiles()

    private enum Failure: Error { case refused }

    private let folder = URL.cachesDirectory.appending(path: "Closures")
    private let tagKey = "closure-tags"

    func closures(for race: Race) async throws -> [Closure] {
        let area = OfficialClosures.Area(race), hours = OfficialClosures.hours(of: race)
        var out = try read(try await file(OfficialClosures.planned), area, hours)
        // The small file has the closures of this moment, so it is only useful just before the race.
        if race.start.timeIntervalSinceNow < 86_400, let now = try? await file(OfficialClosures.active) {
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

    /// Downloads the file only when the server has a newer one.
    private func file(_ url: URL) async throws -> URL {
        let file = folder.appending(path: url.lastPathComponent)
        var tags = UserDefaults.standard.dictionary(forKey: tagKey) as? [String: String] ?? [:]
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        r.setValue("CheerPlan-iOS/1.0", forHTTPHeaderField: "User-Agent")
        let exists = FileManager.default.fileExists(atPath: file.path)
        if exists, let tag = tags[url.lastPathComponent] { r.setValue(tag, forHTTPHeaderField: "If-None-Match") }
        let (temporary, reply) = try await URLSession.shared.download(for: r)
        let http = reply as? HTTPURLResponse
        if http?.statusCode == 304, exists { return file }
        guard http?.statusCode == 200 else { throw Failure.refused }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: temporary, to: file)
        tags[url.lastPathComponent] = http?.value(forHTTPHeaderField: "ETag")
        UserDefaults.standard.set(tags, forKey: tagKey)
        return file
    }
}
