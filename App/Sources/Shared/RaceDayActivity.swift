import ActivityKit
import Foundation

/// The data for the lock screen. The app and the widget extension both use this file.
struct RaceDayActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// For example "Leave for the 6 km mark".
        var title: String
        /// For example "Cycle, 16 min".
        var detail: String
        /// The word before the time, for example "Leave at".
        var label: String
        var date: Date
    }

    var raceName: String
}
