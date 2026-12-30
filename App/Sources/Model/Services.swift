import ActivityKit
import AVFoundation
import CheerPlanKit
import CoreLocation
import Observation
import UserNotifications

@MainActor @Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    struct Fix: Equatable {
        let place: Coordinate, accuracy: Double, time: Date
    }

    private(set) var fix: Fix?
    var location: Coordinate? { fix?.place }
    private(set) var denied = false
    @ObservationIgnored private let manager = CLLocationManager()
    /// As long as this exists, the location also arrives when the iPhone is locked. iOS shows a sign for it.
    @ObservationIgnored private var background: CLBackgroundActivitySession?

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

    /// Directions also work with a locked screen. Call this while the app is on the screen.
    func navigate(_ on: Bool) {
        if !on {
            background?.invalidate()
            background = nil
            manager.allowsBackgroundLocationUpdates = false
        } else if background == nil {
            background = CLBackgroundActivitySession()
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = true
            manager.pausesLocationUpdatesAutomatically = false
            manager.activityType = .otherNavigation
            manager.startUpdatingLocation()
        }
    }

    func stop() {
        navigate(false)
        manager.stopUpdatingLocation()
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last, l.horizontalAccuracy >= 0, l.horizontalAccuracy < 80 else { return }
        // iOS can first give the last known place, which can be hours old.
        guard l.timestamp.timeIntervalSinceNow > -15 else { return }
        let f = Fix(place: Coordinate(lat: l.coordinate.latitude, lon: l.coordinate.longitude), accuracy: l.horizontalAccuracy, time: l.timestamp)
        MainActor.assumeIsolated { fix = f }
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

    /// Removes the alerts of races that no longer exist.
    static func clean(keep: Set<UUID>) {
        let center = UNUserNotificationCenter.current(), names = keep.map(\.uuidString)
        center.getPendingNotificationRequests { all in
            let old = all.map(\.identifier).filter { id in !names.contains { id.hasPrefix($0) } }
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: old)
        }
    }

    static func clear(race: UUID) {
        let ids = (0..<60).flatMap { ["\(race.uuidString)-leave-\($0)", "\(race.uuidString)-look-\($0)"] }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
    }
}

@MainActor
final class SpeechService: NSObject, AVSpeechSynthesizerDelegate {
    private let voice = AVSpeechSynthesizer()

    override init() {
        super.init()
        voice.delegate = self
    }

    /// Music becomes loud again after the last sentence.
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        guard !synthesizer.isSpeaking else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func say(_ text: String) {
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        // With a locked iPhone, the voice needs an active audio session.
        try? audio.setActive(true)
        voice.stopSpeaking(at: .word)
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: Language.voice)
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
