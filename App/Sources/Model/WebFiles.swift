import Foundation

/// Downloads a file only when the server has a newer one.
actor WebFiles {
    static let shared = WebFiles()

    private enum Failure: Error { case refused }

    private let tagKey = "closure-tags"

    static func place(_ url: URL, in folder: String) -> URL { URL.cachesDirectory.appending(path: folder).appending(path: url.lastPathComponent) }

    func file(_ url: URL, in folder: String) async throws -> URL {
        let file = Self.place(url, in: folder), key = url.lastPathComponent
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        r.setValue("CheerPlan-iOS/1.0", forHTTPHeaderField: "User-Agent")
        let exists = FileManager.default.fileExists(atPath: file.path)
        if exists, let tag = tags[key] { r.setValue(tag, forHTTPHeaderField: "If-None-Match") }
        let (temporary, reply) = try await URLSession.shared.download(for: r)
        let http = reply as? HTTPURLResponse
        if http?.statusCode == 304, exists { return file }
        guard http?.statusCode == 200 else { throw Failure.refused }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: temporary, to: file)
        // Another download can end during this one, so read the tags again.
        var all = tags
        all[key] = http?.value(forHTTPHeaderField: "ETag")
        UserDefaults.standard.set(all, forKey: tagKey)
        return file
    }

    private var tags: [String: String] { UserDefaults.standard.dictionary(forKey: tagKey) as? [String: String] ?? [:] }
}
