import ActivityKit
import AVFoundation
import CheerPlanKit
import CoreLocation
import Observation
import UserNotifications

@MainActor @Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    private(set) var location: Coordinate?
    private(set) var denied = false
    @ObservationIgnored private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 4
    }

    func start() {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.startUpdatingLocation()
    }

    /// Waits for the answer to the location question, so that the next question comes after it.
    func answered() async {
        while manager.authorizationStatus == .notDetermined, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(300)) }
    }

    func stop() { manager.stopUpdatingLocation() }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last, l.horizontalAccuracy >= 0, l.horizontalAccuracy < 80 else { return }
        let c = Coordinate(lat: l.coordinate.latitude, lon: l.coordinate.longitude)
        MainActor.assumeIsolated { location = c }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        MainActor.assumeIsolated { denied = status == .denied || status == .restricted }
    }
}

/// Alerts stay on the iPhone, so they also work without a network connection.
enum AlertService {
    static func ask() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func plan(_ alerts: [RaceAlert], race: UUID) {
        let center = UNUserNotificationCenter.current()
        clear(race: race)
        for a in alerts.prefix(40) {
            let c = UNMutableNotificationContent()
            c.title = a.title
            c.body = a.body
            c.sound = .default
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: a.date)
            center.add(UNNotificationRequest(identifier: "\(race.uuidString)-\(a.id)", content: c,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
    }

    static func clear(race: UUID) {
        let ids = (0..<60).flatMap { ["\(race.uuidString)-leave-\($0)", "\(race.uuidString)-look-\($0)"] }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
    }
}

@MainActor
final class SpeechService {
    private let voice = AVSpeechSynthesizer()

    func say(_ text: String) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        voice.stopSpeaking(at: .word)
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "en-GB")
        voice.speak(u)
    }

    func stop() { voice.stopSpeaking(at: .immediate) }
}

@MainActor
enum LockScreenService {
    static func show(_ state: RaceDayActivity.ContentState, race: String) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let content = ActivityContent(state: state, staleDate: state.date.addingTimeInterval(1800))
        if let now = Activity<RaceDayActivity>.activities.first {
            Task { await now.update(content) }
        } else {
            _ = try? Activity.request(attributes: RaceDayActivity(raceName: race), content: content)
        }
    }

    static func end() {
        for a in Activity<RaceDayActivity>.activities { Task { await a.end(nil, dismissalPolicy: .immediate) } }
    }
}
