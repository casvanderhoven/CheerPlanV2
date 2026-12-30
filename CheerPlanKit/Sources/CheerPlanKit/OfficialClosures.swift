import CZlib
import Foundation

/// Road closures that Dutch road authorities publish through NDW (Nationaal Dataportaal Wegverkeer), in the DATEX II format.
/// The app reads the complete public file and keeps only the closures around the race. NDW does not receive the place of the race.
public enum OfficialClosures {
    public enum Failure: Error, Equatable { case damaged }

    /// Planned roadworks and events for the coming months. About 13 MB.
    public static let planned = URL(string: "https://opendata.ndw.nu/planningsfeed_wegwerkzaamheden_en_evenementen.xml.gz")!
    /// Closures that are active now. About 0.1 MB.
    public static let active = URL(string: "https://opendata.ndw.nu/tijdelijke_verkeersmaatregelen_afsluitingen.xml.gz")!

    public struct Area: Sendable {
        let south: Double, north: Double, west: Double, east: Double

        /// The area in which the supporter can travel.
        public init(_ race: Race, margin: Double = 1500) {
            let all = race.course.points + (race.home.map { [$0.coordinate] } ?? [])
            let lats = all.map(\.lat), lons = all.map(\.lon), k = margin / 111_195
            let wide = k / max(0.2, cos((lats.first ?? 0) * .pi / 180))
            south = (lats.min() ?? 0) - k
            north = (lats.max() ?? 0) + k
            west = (lons.min() ?? 0) - wide
            east = (lons.max() ?? 0) + wide
        }

        /// True when the line can go through this area.
        func touches(_ line: [Coordinate]) -> Bool {
            guard let a = line.first else { return false }
            var s = a.lat, n = a.lat, w = a.lon, e = a.lon
            for c in line {
                s = min(s, c.lat)
                n = max(n, c.lat)
                w = min(w, c.lon)
                e = max(e, c.lon)
            }
            return s <= north && n >= south && w <= east && e >= west
        }
    }

    /// The time in which the supporter travels: from three hours before the start to two hours after the last finish.
    public static func hours(of race: Race) -> ClosedRange<Date> {
        let end = race.runners.map { $0.startOffset + $0.finishSeconds }.max() ?? 0
        return race.start.addingTimeInterval(-3 * 3600)...race.start.addingTimeInterval(end + 2 * 3600)
    }

    /// Reads a file and gives the closures in this area at this time.
    public static func read(_ file: URL, in area: Area, during hours: ClosedRange<Date>) throws -> [Closure] {
        var out: [Closure] = [], buffer: [UInt8] = []
        try GzipReader.read(file) { part in
            buffer.append(contentsOf: part)
            let used = buffer.withUnsafeBytes { situations(in: $0) { out += closures(in: $0, area, hours) } }
            if used > 0 { buffer.removeFirst(used) }
        }
        // The file must end after the last situation. If not, a part of the download is missing.
        guard buffer.count < 4096 else { throw Failure.damaged }
        return merge(out)
    }

    /// Keeps the choices of the supporter when a new file arrives.
    /// The race list and the Dutch road authorities are two sources. New data from one source keeps the data from the other one.
    public static func update(_ old: [Closure], with new: [Closure], fromList: Bool = false) -> [Closure] {
        let opened = Set(old.filter { $0.isOpen }.compactMap(\.official?.id))
        return old.filter { $0.official == nil || $0.isFromList != fromList } + new.map { c in
            var c = c
            if let id = c.official?.id, opened.contains(id) { c.official?.reopened = true }
            return c
        }
    }

    // MARK: Reading

    private static let end = Array("situation>".utf8)

    /// Gives each complete situation and returns the number of bytes that are done.
    private static func situations(in bytes: UnsafeRawBufferPointer, _ use: (UnsafeRawBufferPointer) -> Void) -> Int {
        var at = 0, done = 0
        while let hit = find(end, in: bytes, from: at) {
            at = hit + end.count
            // Only a closing tag: "</situation>" or "</prefix:situation>".
            var i = hit - 1
            while i > done, i > hit - 12, bytes[i] != UInt8(ascii: "<"), bytes[i] != UInt8(ascii: ">") { i -= 1 }
            guard i >= done, bytes[i] == UInt8(ascii: "<"), bytes[i + 1] == UInt8(ascii: "/") else { continue }
            use(UnsafeRawBufferPointer(rebasing: bytes[done..<at]))
            done = at
        }
        return done
    }

    static func find(_ word: [UInt8], in bytes: UnsafeRawBufferPointer, from: Int) -> Int? {
        guard from < bytes.count, let base = bytes.baseAddress else { return nil }
        return word.withUnsafeBytes { w in
            memmem(base + from, bytes.count - from, w.baseAddress!, w.count).map { base.distance(to: UnsafeRawPointer($0)) }
        }
    }

    private static let types = [Array("roadClosed".utf8), Array("carriagewayClosures".utf8)]

    static func closures(in bytes: UnsafeRawBufferPointer, _ area: Area, _ hours: ClosedRange<Date>) -> [Closure] {
        guard mayTouch(area, bytes), types.contains(where: { find($0, in: bytes, from: 0) != nil }) else { return [] }
        let records = Element.read(bytes).all("situationRecord")
        // Some vehicles can use a closed road, for example bicycles. The exception has the same line as the closure.
        var allowed: [String: Set<TravelMode>] = [:]
        for r in records where r.text("roadOrCarriagewayOrLaneManagementType") == "useOfSpecifiedLanesOrCarriagewaysAllowed" {
            for line in r.all("posList") { allowed[line.text, default: []].formUnion(modes(r, exception: true)) }
        }
        return records.compactMap { r in
            guard let type = r.text("roadOrCarriagewayOrLaneManagementType"), type == "roadClosed" || type == "carriagewayClosures",
                  r.text("complianceOption") != "advisory", let id = r.id,
                  let place = r.first("locationReference"), let shape = place.first("posList") else { return nil }
            let modes = modes(r, exception: false).subtracting(allowed[shape.text] ?? [])
            guard !modes.isEmpty, let period = period(r, hours) else { return nil }
            let line = coordinates(shape.text)
            guard line.count > 1, area.touches(line) else { return nil }
            var c = Closure(name: "", lines: [line], scope: .everyone)
            c.official = .init(id: id, authority: r.first("sourceName")?.text("value") ?? "", reason: reason(r), from: period.lowerBound,
                               until: period.upperBound == .distantFuture ? nil : period.upperBound, bothWays: type == "roadClosed")
            c.modes = TravelMode.onStreets.filter(modes.contains)
            return c
        }
    }

    private static let shape = Array("posList>".utf8)

    /// A fast first check on the start of each line. Most of the file is about another part of the country.
    private static func mayTouch(_ area: Area, _ bytes: UnsafeRawBufferPointer) -> Bool {
        var at = 0
        while let hit = find(shape, in: bytes, from: at) {
            at = hit + shape.count
            let text = String(decoding: bytes[at..<min(bytes.count, at + 48)], as: UTF8.self).split { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "<" }
            guard text.count > 1, let lat = Double(text[0]), let lon = Double(text[1]) else { continue }
            // A closure can start 25 km outside the area and still go through it.
            if lat > area.south - 0.25, lat < area.north + 0.25, lon > area.west - 0.4, lon < area.east + 0.4 { return true }
        }
        return false
    }

    private static func coordinates(_ text: String) -> [Coordinate] {
        let n = text.split { $0 == " " || $0 == "\n" || $0 == "\t" }.compactMap { Double($0) }
        return stride(from: 0, to: n.count - 1, by: 2).map { Coordinate(lat: n[$0], lon: n[$0 + 1]) }
    }

    /// The travel modes that this record is about. A closure without vehicles is for all vehicles, but not for people on foot.
    private static func modes(_ r: Element, exception: Bool) -> Set<TravelMode> {
        let groups = r.all("forVehiclesWithCharacteristicsOf")
        if groups.isEmpty { return exception ? [] : [.drive, .cycle] }
        var out: Set<TravelMode> = []
        // A group without a vehicle type is about the size or the use of a vehicle, for example the emergency services.
        for type in groups.flatMap({ $0.all("vehicleType") }).map(\.text) {
            switch type {
            case "bicycle": out.insert(.cycle)
            case "car", "carOrLightVehicle", "motorVehicle": out.insert(.drive)
            case "anyVehicle", "allVehicles": out.formUnion([.drive, .cycle])
            default: break
            }
        }
        return out
    }

    private static func reason(_ r: Element) -> Closure.Reason {
        switch r.first("cause")?.text("causeType") {
        case "roadMaintenance", "constructionWork": .roadworks
        case "publicEvent": .event
        case "accident": .accident
        default: .other
        }
    }

    /// The part of the validity that overlaps the hours of the race.
    private static func period(_ r: Element, _ hours: ClosedRange<Date>) -> ClosedRange<Date>? {
        guard let v = r.first("validityTimeSpecification"), let start = v.text("overallStartTime").flatMap(date) else { return nil }
        let end = v.text("overallEndTime").flatMap(date) ?? .distantFuture
        guard end >= start, start <= hours.upperBound, end >= hours.lowerBound else { return nil }
        let parts = v.all("validPeriod").compactMap { p -> ClosedRange<Date>? in
            let a = p.text("startOfPeriod").flatMap(date) ?? start, b = p.text("endOfPeriod").flatMap(date) ?? end
            return a <= b ? a...b : nil
        }
        return (parts.isEmpty ? [start...end] : parts).first { $0.overlaps(hours) }
    }

    /// Reads "2026-12-16T07:03:22.439459Z", with or without a fraction. A date formatter is too slow for a large file.
    static func date(_ s: String) -> Date? {
        let u = Array(s.utf8)
        guard u.count >= 19 else { return nil }
        func n(_ a: Int, _ b: Int) -> Int? {
            var v = 0
            for c in u[a..<b] {
                guard (48...57).contains(c) else { return nil }
                v = v * 10 + Int(c) - 48
            }
            return v
        }
        guard let y = n(0, 4), let mo = n(5, 7), let d = n(8, 10), let h = n(11, 13), let mi = n(14, 16), let sec = n(17, 19) else { return nil }
        // Days since 1970, for the Gregorian calendar.
        let yy = mo <= 2 ? y - 1 : y, era = yy / 400, yoe = yy - era * 400
        let doy = (153 * (mo > 2 ? mo - 3 : mo + 9) + 2) / 5 + d - 1
        let days = era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
        var t = Double(days * 86_400 + h * 3600 + mi * 60 + sec)
        if let sign = u[19...].lastIndex(where: { $0 == UInt8(ascii: "+") || $0 == UInt8(ascii: "-") }), u.count >= sign + 6,
           let zh = n(sign + 1, sign + 3), let zm = n(sign + 4, sign + 6) {
            t -= Double(zh * 3600 + zm * 60) * (u[sign] == UInt8(ascii: "+") ? 1 : -1)
        }
        return Date(timeIntervalSince1970: t)
    }

    /// A closure for both directions often has one record for each direction. One item in the list is enough.
    static func merge(_ all: [Closure]) -> [Closure] {
        struct Key: Hashable { let ends: Set<Coordinate>, count: Int, pair: String?, modes: [TravelMode]? }
        var out: [Closure] = [], known: [Key: Int] = [:], ids: Set<String> = []
        for c in all {
            guard let o = c.official, ids.insert(o.id).inserted, let line = c.lines.first, let a = line.first, let b = line.last else { continue }
            // The two directions have the same number with AB and BA at the end. Their lines can be a little different.
            let pair = o.id.hasSuffix("_AB") || o.id.hasSuffix("_BA") ? String(o.id.dropLast(3)) : nil
            let key = pair == nil ? Key(ends: [a, b], count: line.count, pair: nil, modes: c.modes) : Key(ends: [], count: 0, pair: pair, modes: c.modes)
            if let i = known[key], let first = out[i].lines.first {
                if pair != nil || first.first != a || first.first == first.last { out[i].official?.bothWays = true }
                if let u = out[i].official?.until { out[i].official?.until = o.until.map { max($0, u) } }
                if let f = out[i].official?.from { out[i].official?.from = min(f, o.from) }
            } else {
                known[key] = out.count
                out.append(c)
            }
        }
        return out
    }

    // MARK: The Netherlands

    /// The border, with an error of about 2 km. Outside it, the app must not say that it checked the closures.
    private static let border: [(Double, Double)] = [
        (51.37, 3.35), (51.24, 3.43), (51.21, 3.79), (51.24, 4.07), (51.29, 4.24), (51.38, 4.28), (51.46, 4.54), (51.48, 4.83), (51.42, 4.93),
        (51.45, 5.08), (51.31, 5.15), (51.26, 5.52), (51.16, 5.85), (51.10, 5.80), (51.03, 5.76), (50.92, 5.73), (50.87, 5.65), (50.75, 5.70),
        (50.75, 6.02), (50.85, 6.02), (50.91, 6.09), (51.04, 5.87), (51.05, 5.96), (51.15, 6.17), (51.36, 6.22), (51.49, 6.21), (51.67, 6.04),
        (51.74, 5.95), (51.83, 5.97), (51.84, 6.17), (51.90, 6.40), (51.83, 6.73), (51.97, 6.83), (52.10, 6.76), (52.12, 6.99), (52.23, 7.07),
        (52.39, 7.07), (52.46, 6.95), (52.44, 6.70), (52.55, 6.71), (52.64, 6.75), (52.64, 7.04), (52.82, 7.07), (53.00, 7.20), (53.24, 7.22),
        (53.36, 6.98), (53.62, 6.60), (53.55, 5.40), (53.15, 4.75), (52.50, 4.50), (52.00, 3.95), (51.60, 3.50)
    ]

    /// True when at least a part of the course is in the Netherlands.
    public static func covers(_ course: Course) -> Bool {
        stride(from: 0, through: course.length, by: 1000).contains { m in
            let c = course.coordinate(at: m)
            var inside = false, j = border.count - 1
            for i in border.indices {
                let a = border[i], b = border[j]
                if (a.0 > c.lat) != (b.0 > c.lat), c.lon < (b.1 - a.1) * (c.lat - a.0) / (b.0 - a.0) + a.1 { inside.toggle() }
                j = i
            }
            return inside
        }
    }
}

/// A small XML reader for one situation. The normal parser needs too much time for a file of this size.
final class Element {
    let name: String
    let id: String?
    private(set) var text = ""
    private(set) var children: [Element] = []

    init(name: String, id: String? = nil) {
        self.name = name
        self.id = id
    }

    /// All elements with this name, at any depth.
    func all(_ name: String) -> [Element] { children.flatMap { ($0.name == name ? [$0] : []) + $0.all(name) } }

    func first(_ name: String) -> Element? {
        for c in children {
            if c.name == name { return c }
            if let hit = c.first(name) { return hit }
        }
        return nil
    }

    func text(_ name: String) -> String? { first(name)?.text }

    static func read(_ bytes: UnsafeRawBufferPointer) -> Element {
        let root = Element(name: "")
        var stack = [root], i = 0
        let n = bytes.count
        func string(_ a: Int, _ b: Int) -> String { String(decoding: bytes[a..<b], as: UTF8.self) }
        while i < n {
            guard let open = OfficialClosures.find([UInt8(ascii: "<")], in: bytes, from: i) else { break }
            guard let close = OfficialClosures.find([UInt8(ascii: ">")], in: bytes, from: open) else { break }
            i = close + 1
            let kind = bytes[open + 1]
            if kind == UInt8(ascii: "?") || kind == UInt8(ascii: "!") { continue }
            if kind == UInt8(ascii: "/") {
                if stack.count > 1 { stack.removeLast() }
                continue
            }
            let ends = bytes[close - 1] == UInt8(ascii: "/")
            var stop = open + 1, begin = open + 1
            while stop < close, bytes[stop] > 32, bytes[stop] != UInt8(ascii: "/") {
                if bytes[stop] == UInt8(ascii: ":") { begin = stop + 1 }
                stop += 1
            }
            let name = string(begin, stop)
            var id: String?
            if name == "situationRecord" {
                let tag = string(stop, close)
                if let r = tag.range(of: " id=\"") { id = String(tag[r.upperBound...].prefix { $0 != "\"" }) }
            }
            let e = Element(name: name, id: id)
            stack[stack.count - 1].children.append(e)
            if ends { continue }
            stack.append(e)
            // Only the last element of a branch has text that is useful.
            let next = OfficialClosures.find([UInt8(ascii: "<")], in: bytes, from: i) ?? n
            if next > i, next + 1 < n, bytes[next + 1] == UInt8(ascii: "/") { e.text = plain(string(i, next)) }
        }
        return root
    }

    private static func plain(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.contains("&") else { return t }
        return [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"), ("&amp;", "&")].reduce(t) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }
}

/// Opens a .gz file in small parts, so that a large file needs little memory.
enum GzipReader {
    static func read(_ file: URL, _ use: (UnsafeRawBufferPointer) throws -> Void) throws {
        guard let stream = InputStream(url: file) else { throw CocoaError(.fileNoSuchFile) }
        stream.open()
        defer { stream.close() }
        var z = z_stream()
        // 32: the library finds the gzip header itself.
        guard inflateInit2_(&z, 15 + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw OfficialClosures.Failure.damaged }
        defer { inflateEnd(&z) }
        let size = 1 << 18
        let input = UnsafeMutablePointer<UInt8>.allocate(capacity: size), output = UnsafeMutablePointer<UInt8>.allocate(capacity: size * 4)
        defer {
            input.deallocate()
            output.deallocate()
        }
        var state = Z_OK
        while state != Z_STREAM_END {
            try Task.checkCancellation()
            let count = stream.read(input, maxLength: size)
            guard count > 0 else { throw OfficialClosures.Failure.damaged }
            z.next_in = input
            z.avail_in = UInt32(count)
            repeat {
                z.next_out = output
                z.avail_out = UInt32(size * 4)
                state = inflate(&z, Z_NO_FLUSH)
                guard state == Z_OK || state == Z_STREAM_END || state == Z_BUF_ERROR else { throw OfficialClosures.Failure.damaged }
                try use(UnsafeRawBufferPointer(start: output, count: size * 4 - Int(z.avail_out)))
            } while state != Z_STREAM_END && z.avail_out == 0
        }
    }
}
