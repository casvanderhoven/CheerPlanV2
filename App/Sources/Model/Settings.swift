import CheerPlanKit
import SwiftUI

enum SettingKey {
    static let unit = "unit"
    static let voice = "voice"
}

extension DistanceUnit: @retroactive Identifiable {
    public var id: String { rawValue }
}

extension TravelMode {
    var label: String {
        switch self {
        case .walk: t("Walk", "Lopen")
        case .cycle: t("Cycle", "Fietsen")
        case .drive: t("Drive", "Auto")
        }
    }

    var icon: String {
        switch self {
        case .walk: "figure.walk"
        case .cycle: "bicycle"
        case .drive: "car"
        }
    }
}

extension Date {
    var clock: String { formatted(date: .omitted, time: .shortened) }
    var shortDay: String { formatted(.dateTime.day().month(.abbreviated)) }
    var day: String { formatted(.dateTime.weekday(.wide).day().month(.wide)) }
}

extension Color {
    /// The course and the runner.
    static let runner = Color("Runner")
    /// The way of the supporter. A map does not always use the accent colour of the app, so this is a fixed name.
    static let way = Color("AccentColor")
}
