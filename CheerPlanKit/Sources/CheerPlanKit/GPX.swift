import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public struct GPXFile: Sendable {
    public let name: String?
    public let course: Course

    public enum Failure: Error, Equatable { case notReadable, noTrack }

    public init(data: Data) throws {
        let reader = Reader(), parser = XMLParser(data: data)
        parser.delegate = reader
        let finished = parser.parse()
        // Track points are the best source. Some files have only a route or way points.
        let points = [reader.track, reader.route, reader.way].first { $0.count > 1 }
        guard let points else { throw finished ? Failure.noTrack : Failure.notReadable }
        do { course = try Course(points: points) } catch { throw Failure.noTrack }
        name = reader.name.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var track: [Coordinate] = [], route: [Coordinate] = [], way: [Coordinate] = []
        var name: String?
        private var text = "", stack: [String] = []

        func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            let tag = element.split(separator: ":").last.map(String.init) ?? element
            stack.append(tag)
            text = ""
            guard ["trkpt", "rtept", "wpt"].contains(tag),
                  let lat = attributes["lat"].flatMap(Double.init), let lon = attributes["lon"].flatMap(Double.init) else { return }
            let c = Coordinate(lat: lat, lon: lon)
            switch tag {
            case "trkpt": track.append(c)
            case "rtept": route.append(c)
            default: way.append(c)
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
            let parent = stack.dropLast().last
            if stack.last == "name", name == nil, ["metadata", "trk", "rte"].contains(parent) { name = text }
            stack.removeLast()
        }
    }
}
