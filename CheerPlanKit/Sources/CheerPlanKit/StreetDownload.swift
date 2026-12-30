import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Downloads the streets of the race area from OpenStreetMap.
public enum StreetDownload {
    public enum Failure: Error { case refused(Int) }

    /// The first service allows use by an app. The second one is for a failure of the first.
    static let services = ["https://overpass.private.coffee/api/interpreter", "https://overpass-api.de/api/interpreter"]

    /// Asks the second service when the first one fails or gives no answer after some seconds. The first good answer wins.
    public static func network(for course: Course, home: Coordinate?, reach: Double = 1800) async throws -> RoadNetwork {
        let query = Overpass.query(for: course, home: home, reach: reach)
        return try await withThrowingTaskGroup(of: Result<RoadNetwork, Error>.self) { group in
            func ask(_ service: String) {
                group.addTask {
                    do {
                        var network = try await get(service, query)
                        network.home = home
                        return .success(network)
                    } catch { return .failure(error) }
                }
            }
            var left = services.dropFirst(), last: Error = Failure.refused(0), running = 1
            ask(services[0])
            group.addTask {
                try await Task.sleep(nanoseconds: 12_000_000_000)
                return .failure(Slow())
            }
            defer { group.cancelAll() }
            while let reply = try await group.next() {
                switch reply {
                case .success(let network): return network
                case .failure(let error):
                    if !(error is Slow) {
                        running -= 1
                        last = error
                    }
                    if let next = left.popFirst() {
                        running += 1
                        ask(next)
                    } else if running == 0 { throw last }
                }
            }
            throw last
        }
    }

    private struct Slow: Error {}

    private static func get(_ service: String, _ query: String) async throws -> RoadNetwork {
        guard let url = URL(string: service) else { throw Failure.refused(0) }
        var r = URLRequest(url: url, timeoutInterval: 100)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.setValue("CheerPlan-iOS/1.0", forHTTPHeaderField: "User-Agent")
        var free = CharacterSet.alphanumerics
        free.insert(charactersIn: "-._~")
        r.httpBody = Data(("data=" + (query.addingPercentEncoding(withAllowedCharacters: free) ?? "")).utf8)
        let (data, reply) = try await URLSession.shared.data(for: r)
        let code = (reply as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Failure.refused(code) }
        return try Overpass.network(from: data)
    }
}
