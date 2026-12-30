import CheerPlanKit
import SwiftUI

enum SettingKey {
    static let unit = "unit"
    static let voice = "voice"
    /// The last travel choices, as a start for the next race.
    static let travel = "travel"
    static let slow = "slow"
}

extension DistanceUnit: @retroactive Identifiable {
    public var id: String { rawValue }

    /// Miles in the United States and the United Kingdom, where the signs along a race also show miles.
    static let local: DistanceUnit = Locale.current.measurementSystem == .metric ? .kilometres : .miles
}

extension TravelMode {
    var label: String {
        switch self {
        case .walk: t("Walk", "Lopen")
        case .cycle: t("Cycle", "Fietsen")
        case .drive: t("Drive", "Auto")
        case .transit: t("Metro or train", "Metro of trein")
        }
    }

    var icon: String {
        switch self {
        case .walk: "figure.walk"
        case .cycle: "bicycle"
        case .drive: "car"
        case .transit: "tram"
        }
    }
}

extension Date {
    var clock: String { formatted(date: .omitted, time: .shortened) }
    /// A clock with AM and PM needs more room.
    static let clockWidth: CGFloat = (DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "").contains("a") ? 78 : 52
    var shortDay: String { formatted(.dateTime.day().month(.abbreviated)) }
    var day: String { formatted(.dateTime.weekday(.wide).day().month(.wide)) }
}

extension Color {
    /// The course and the runner.
    static let runner = Color("Runner")
    /// The way of the supporter. A map does not always use the accent colour of the app, so this is a fixed name.
    static let way = Color("AccentColor")
}
