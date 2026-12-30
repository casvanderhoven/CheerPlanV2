import Foundation

public enum RoadKind: UInt8, Codable, Sendable {
    case main, street, service, track, cycleway, footway, path, steps, motorway
}

/// The streets of the race area. The app downloads them one time and then works without a network connection.
public struct RoadNetwork: Codable, Sendable {
    public struct Way: Codable, Sendable {
        public var nodes: [Int32]
        public var kind: RoadKind
        public var name: Int32
        /// See the `Flag` values.
        public var flags: UInt16
    }

    public enum Flag {
        public static let bridgeOrTunnel: UInt16 = 1
        public static let oneWay: UInt16 = 2
        public static let oneWayForBicycles: UInt16 = 4
        public static let noFoot: UInt16 = 8
        public static let noBicycle: UInt16 = 16
        public static let noCar: UInt16 = 32
    }

    /// A public car park.
    public struct CarPark: Codable, Hashable, Sendable {
        public var coordinate: Coordinate
        public var name: String

        public init(coordinate: Coordinate, name: String) {
            self.coordinate = coordinate
            self.name = name
        }
    }

    /// Latitude and longitude, multiplied by one million.
    public var lat: [Int32]
    public var lon: [Int32]
    public var names: [String]
    public var ways: [Way]
    /// Nil for streets that an older version of the app downloaded.
    public var carParks: [CarPark]?
    /// The start place of the supporter at the time of the download.
    public var home: Coordinate?

    public init(lat: [Int32], lon: [Int32], names: [String], ways: [Way], carParks: [CarPark]? = nil, home: Coordinate? = nil) {
        self.lat = lat
        self.lon = lon
        self.names = names
        self.ways = ways
        self.carParks = carParks
        self.home = home
    }

    /// False when a place is outside the downloaded area, so that a route from there is not possible.
    public func covers(_ c: Coordinate) -> Bool {
        if let home, home.distance(to: c) < 300 { return true }
        let dLat = 400 / 111_195.0, dLon = dLat / max(0.2, cos(c.lat * .pi / 180))
        let south = Int32((c.lat - dLat) * 1e6), north = Int32((c.lat + dLat) * 1e6)
        let west = Int32((c.lon - dLon) * 1e6), east = Int32((c.lon + dLon) * 1e6)
        return lat.indices.contains { lat[$0] > south && lat[$0] < north && lon[$0] > west && lon[$0] < east }
    }

    public func coordinate(_ i: Int) -> Coordinate { Coordinate(lat: Double(lat[i]) / 1e6, lon: Double(lon[i]) / 1e6) }
}

/// Reads street data from the OpenStreetMap Overpass service.
public enum Overpass {
    public enum Failure: Error, Equatable { case empty, incomplete }

    /// The request for all useful streets around the course and the start place of the supporter.
    public static func query(for course: Course, home: Coordinate?, reach: Double = 1800) -> String {
        // The service must not learn the address of the supporter. The request has a place on a grid of about 1 km.
        let grid = 0.01, home = home.map { Coordinate(lat: ($0.lat / grid).rounded() * grid, lon: ($0.lon / grid).rounded() * grid) }
        let all = course.points + (home.map { [$0] } ?? [])
        let lats = all.map(\.lat), lons = all.map(\.lon)
        let number = { (v: Double) in String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), v) }
        let south = lats.min() ?? 0, north = lats.max() ?? 0, west = lons.min() ?? 0, east = lons.max() ?? 0
        let k = max(0.2, cos(south * .pi / 180)), dLat = 0.012, dLon = 0.012 / k
        let area = ((north - south) + 2 * dLat) * 111 * ((east - west) + 2 * dLon) * 111 * k
        let frame = [((south - dLat) / grid).rounded(.down), ((west - dLon) / grid).rounded(.down), ((north + dLat) / grid).rounded(.up), ((east + dLon) / grid).rounded(.up)].map { number($0 * grid) }.joined(separator: ",")
        var box = frame, main = ""
        if area >= 130 {
            // For a long course, a band along the course keeps the download small.
            var line = home.map { [$0, course.coordinate(at: course.nearest(to: $0).metres)] } ?? []
            line += stride(from: 0, through: course.length, by: 1000).map { course.coordinate(at: $0) }
            box = "around:\(Int(reach))," + line.map { number($0.lat) + "," + number($0.lon) }.joined(separator: ",")
            // A car from far away uses the main roads outside this band.
            main = #"way["highway"~"^(motorway|trunk|primary|secondary)(_link)?$"]["area"!="yes"]"# + "(\(frame));"
        }
        return """
        [out:json][timeout:90][maxsize:300000000];
        (way["highway"~"^(motorway|primary|secondary|tertiary|trunk|unclassified|residential|living_street|pedestrian|service|track|cycleway|footway|path|steps|bridleway)(_link)?$"]\
        ["service"!~"^(driveway|parking_aisle)$"]["area"!="yes"](\(box));\(main));
        out body geom qt;
        nwr["amenity"="parking"]["access"!~"^(private|no|customers|permit|residents|employees)$"]\
        ["parking"!~"^(street_side|lane|on_kerb|half_on_kerb|shoulder)$"](\(box));
        out center qt;
        """
    }

    private struct Reply: Decodable {
        struct Point: Decodable { let lat: Double, lon: Double }
        struct Element: Decodable {
            let type: String
            let nodes: [Int64]?
            let geometry: [Point?]?
            let lat: Double?, lon: Double?
            let center: Point?
            let tags: [String: String]?
        }
        let elements: [Element]
        let remark: String?
    }

    public static func network(from data: Data) throws -> RoadNetwork {
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        if let remark = reply.remark, remark.contains("error") { throw Failure.incomplete }
        var net = RoadNetwork(lat: [], lon: [], names: [""], ways: [])
        var index: [Int64: Int32] = [:], nameIndex: [String: Int32] = ["": 0]
        var parks: [RoadNetwork.CarPark] = []
        for e in reply.elements where e.tags?["amenity"] == "parking" {
            guard let c = e.center.map({ Coordinate(lat: $0.lat, lon: $0.lon) }) ?? e.lat.flatMap({ lat in e.lon.map { Coordinate(lat: lat, lon: $0) } }) else { continue }
            parks.append(.init(coordinate: c, name: e.tags?["name"] ?? ""))
        }
        net.carParks = parks
        for e in reply.elements where e.type == "way" {
            guard let ids = e.nodes, let shape = e.geometry, ids.count == shape.count, let tags = e.tags,
                  let kind = kind(tags["highway"] ?? "") else { continue }
            let flags = flags(tags)
            // Private ground is not useful for a supporter.
            if flags & 56 == 56 { continue }
            var list: [Int32] = []
            for (id, p) in zip(ids, shape) {
                guard let p else { continue }
                if let known = index[id] { list.append(known) } else {
                    let i = Int32(net.lat.count)
                    index[id] = i
                    net.lat.append(Int32((p.lat * 1e6).rounded()))
                    net.lon.append(Int32((p.lon * 1e6).rounded()))
                    list.append(i)
                }
            }
            guard list.count > 1 else { continue }
            let name = tags["name"] ?? tags["ref"] ?? ""
            let n: Int32
            if let known = nameIndex[name] { n = known } else {
                n = Int32(net.names.count)
                nameIndex[name] = n
                net.names.append(name)
            }
            net.ways.append(.init(nodes: list, kind: kind, name: n, flags: flags))
        }
        if net.ways.isEmpty { throw Failure.empty }
        return net
    }

    static func kind(_ highway: String) -> RoadKind? {
        switch highway.replacingOccurrences(of: "_link", with: "") {
        case "motorway": .motorway
        case "primary", "secondary", "trunk": .main
        case "tertiary", "unclassified", "residential", "living_street": .street
        case "service": .service
        case "track": .track
        case "cycleway": .cycleway
        case "footway", "pedestrian": .footway
        case "path", "bridleway": .path
        case "steps": .steps
        default: nil
        }
    }

    static func flags(_ t: [String: String]) -> UInt16 {
        var f: UInt16 = 0
        if let b = t["bridge"], b != "no" { f |= RoadNetwork.Flag.bridgeOrTunnel }
        if let b = t["tunnel"], b != "no" { f |= RoadNetwork.Flag.bridgeOrTunnel }
        if t["oneway"] == "yes" || t["junction"] == "roundabout" || t["highway"] == "motorway" {
            f |= RoadNetwork.Flag.oneWay
            let contra = t["oneway:bicycle"] == "no" || (t["cycleway"] ?? "").hasPrefix("opposite")
            if !contra { f |= RoadNetwork.Flag.oneWayForBicycles }
        }
        let shut: Set<String> = ["no", "private"]
        let yes: Set<String> = ["yes", "designated", "permissive", "destination"]
        let all = shut.contains(t["access"] ?? "")
        let motorroad = t["motorroad"] == "yes" || t["highway"] == "trunk" || (t["highway"] ?? "").hasPrefix("motorway")
        if shut.contains(t["foot"] ?? "") || (all || motorroad) && !yes.contains(t["foot"] ?? "") { f |= RoadNetwork.Flag.noFoot }
        if shut.contains(t["bicycle"] ?? "") || (all || motorroad) && !yes.contains(t["bicycle"] ?? "") { f |= RoadNetwork.Flag.noBicycle }
        let car = t["motorcar"] ?? t["motor_vehicle"] ?? t["vehicle"]
        if shut.contains(car ?? "") || all && !yes.contains(car ?? "") { f |= RoadNetwork.Flag.noCar }
        return f
    }
}
