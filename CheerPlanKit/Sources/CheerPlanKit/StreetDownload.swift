import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Downloads the streets of the race area from OpenStreetMap.
public enum StreetDownload {
    public enum Failure: Error { case refused(Int) }

    /// The first service allows use by an app. The second one is for a failure of the first.
    static let services = ["https://overpass.private.coffee/api/interpreter", "https://overpass-api.de/api/interpreter"]

    public static func network(for course: Course, home: Coordinate?) async throws -> RoadNetwork {
        var last: Error = Failure.refused(0)
        for service in services {
            guard let url = URL(string: service) else { continue }
            var r = URLRequest(url: url, timeoutInterval: 120)
            r.httpMethod = "POST"
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            r.setValue("CheerPlan-iOS/1.0", forHTTPHeaderField: "User-Agent")
            var free = CharacterSet.alphanumerics
            free.insert(charactersIn: "-._~")
            r.httpBody = Data(("data=" + (Overpass.query(for: course, home: home).addingPercentEncoding(withAllowedCharacters: free) ?? "")).utf8)
            do {
                let (data, reply) = try await URLSession.shared.data(for: r)
                let code = (reply as? HTTPURLResponse)?.statusCode ?? 0
                guard code == 200 else { throw Failure.refused(code) }
                var network = try Overpass.network(from: data)
                network.home = home
                return network
            } catch is CancellationError { throw CancellationError() } catch { last = error }
        }
        throw last
    }
}
