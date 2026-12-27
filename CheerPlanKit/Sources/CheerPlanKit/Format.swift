import Foundation

public enum DistanceUnit: String, Codable, CaseIterable, Sendable {
    case kilometres, miles
    public var metres: Double { self == .kilometres ? 1000 : 1609.344 }
    public var short: String { self == .kilometres ? "km" : "mi" }
}

public enum Words {
    /// The name of a place on the course, such as "6 km", "Half" or "Finish".
    public static func mark(_ metres: Double, of course: Course, unit: DistanceUnit) -> String {
        if isFinish(metres, course) { return "Finish" }
        if metres < 60 { return "Start" }
        if isHalf(metres, course) { return t("Half", "Halverwege") }
        let v = (metres / unit.metres * 10).rounded() / 10
        return (v == v.rounded() ? String(Int(v)) : number(v)) + " " + unit.short
    }

    /// The same place inside a sentence: "the finish" or "the 6 km mark".
    public static func place(_ metres: Double, of course: Course, unit: DistanceUnit) -> String {
        if isFinish(metres, course) { return t("the finish", "de finish") }
        if metres < 60 { return t("the start", "de start") }
        if isHalf(metres, course) { return t("the halfway point", "het punt halverwege") }
        let m = mark(metres, of: course, unit: unit)
        return t("the \(m) mark", "het punt op \(m)")
    }

    private static func isFinish(_ metres: Double, _ course: Course) -> Bool { metres >= course.length - 60 }
    private static func isHalf(_ metres: Double, _ course: Course) -> Bool { abs(metres - 21_097.5) < 60 && course.length > 30_000 }

    /// One decimal, with a comma in Dutch.
    public static func number(_ v: Double) -> String {
        let s = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), v)
        return Language.isDutch ? s.replacingOccurrences(of: ".", with: ",") : s
    }

    /// Distances for navigation: rounded, so that they are easy to read and to hear.
    public static func distance(_ metres: Double, unit: DistanceUnit) -> String {
        if unit == .miles {
            let yards = metres * 1.09361
            if yards < 400 { return "\(max(10, Int((yards / 10).rounded()) * 10)) yd" }
            return number(metres / 1609.344) + " mi"
        }
        if metres < 100 { return "\(max(5, Int((metres / 5).rounded()) * 5)) m" }
        if metres < 995 { return "\(Int((metres / 10).rounded()) * 10) m" }
        return number(metres / 1000) + " km"
    }

    public static func minutes(_ seconds: Double) -> Int { max(1, Int((seconds / 60).rounded(.up))) }

    /// The minutes between two times, as a person counts them on a clock: 9:55 to 10:05 is 10.
    public static func minutes(from a: Date, to b: Date) -> Int {
        Int((b.timeIntervalSince1970 / 60).rounded(.down) - (a.timeIntervalSince1970 / 60).rounded(.down))
    }

    /// A number of minutes in the largest useful unit: "12 min", "3 h" or "6 days".
    public static func span(_ minutes: Int) -> String {
        if minutes < 120 { return "\(minutes) min" }
        if minutes < 48 * 60 { return t("\(minutes / 60) h", "\(minutes / 60) uur") }
        return t("\(minutes / 1440) days", "\(minutes / 1440) dagen")
    }

    public static func duration(_ seconds: Double) -> String {
        let m = Int((seconds / 60).rounded())
        return "\(m / 60):" + String(format: "%02d", m % 60)
    }

    public static func compass(_ bearing: Double) -> String {
        let names = Language.isDutch
            ? ["noorden", "noordoosten", "oosten", "zuidoosten", "zuiden", "zuidwesten", "westen", "noordwesten"]
            : ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"]
        return names[Int((bearing / 45).rounded()) % 8]
    }
}

extension Course {
    /// The places at which a race usually measures a time: each 5 km (each 1 km for a short race) and halfway in a marathon.
    public func timingMarks(_ unit: DistanceUnit) -> [Double] {
        let step = (length > 12_000 ? 5 : 1) * unit.metres
        var marks = Array(stride(from: step, to: length - 100, by: step))
        if length > 30_000 { marks = marks.filter { abs($0 - length / 2) > 100 } + [length / 2] }
        return marks.sorted()
    }
}
