import CheerPlanKit
import Foundation
import Observation

/// Race day, from the first departure to the last sighting. Practice uses the same screens with a simulated clock.
@MainActor @Observable
final class RaceDayModel {
    private(set) var race: Race
    private(set) var legs: [LegCheck] = []
    private(set) var now: Date
    /// The route that the navigation shows. It changes when the supporter leaves the route.
    private(set) var route: Route?
    private(set) var progress = 0.0
    private(set) var position: Coordinate?
    private(set) var isRerouting = false
    private(set) var message: String?
    let isPractice: Bool
    let location = LocationService()

    @ObservationIgnored private let store: RaceStore
    @ObservationIgnored private let speech = SpeechService()
    @ObservationIgnored private var shift: TimeInterval = 0
    @ObservationIgnored private var departed: Date?
    @ObservationIgnored private var away = 0
    @ObservationIgnored private var spoken: Set<String> = []
    @ObservationIgnored private var voice = true
    /// The state before the last closed road, for a wrong tap.
    private var beforeClosing: (closures: [Closure], route: Route, progress: Double, departed: Date?)?

    init(race: Race, practice: Bool, store: RaceStore) {
        var r = race
        isPractice = practice
        self.store = store
        if practice || r.session == nil { r.session = RaceDaySession(start: r.start) }
        self.race = r
        now = .now
    }

    var session: RaceDaySession { race.session ?? RaceDaySession(start: race.start) }
    var spot: Spot? { race.currentSpot }
    var leg: LegCheck? { legs.indices.contains(session.index) ? legs[session.index] : nil }
    var nextLeg: LegCheck? { legs.indices.contains(session.index + 1) ? legs[session.index + 1] : nil }
    var isOverdue: Bool { race.isOverdue(at: now) }

    // MARK: Clock

    func begin(voice: Bool) async {
        self.voice = voice && !isPractice
        legs = await PlanEngine.shared.check(race)
        if isPractice, let first = legs.first { shift = first.leaveBy.addingTimeInterval(-120).timeIntervalSinceNow }
        now = Date().addingTimeInterval(shift)
        if !isPractice {
            store.save(race)
            location.start()
            await location.answered()
            _ = await AlertService.ask()
        }
        if session.phase == .travel { await findRoute() }
        publish()
    }

    /// Called each second while the screen is visible.
    func tick() async {
        now = Date().addingTimeInterval(shift)
        guard session.phase == .travel, let route else { return }
        if isPractice {
            let spent = now.timeIntervalSince(departed ?? now) - race.spots[session.index].mode.fixedSeconds
            progress = route.length * min(1, max(0, spent / max(1, route.movingSeconds)))
            position = route.coordinate(at: progress)
            return
        }
        guard let here = location.location else { return }
        position = here
        let p = route.progress(of: here, after: progress)
        if p.offset < 45 {
            progress = p.metres
            away = 0
        } else {
            away += 1
            if away >= 6, !isRerouting { await findRoute(from: here) }
        }
        speak()
    }

    func stop() {
        location.stop()
        speech.stop()
        if session.phase == .finished { LockScreenService.end() }
    }

    /// Practice only: go to the next moment at which something changes.
    func skipAhead() async {
        let target: Date?
        switch session.phase {
        case .leave, .missed: target = leg?.leaveBy
        case .travel:
            guard let route else { return }
            // Go to the next instruction, so that each direction is visible.
            let next = route.steps.first { $0.at > progress + 60 }?.at ?? route.length
            let goal = next >= route.length ? route.length : max(progress + 1, next - 40)
            target = now.addingTimeInterval((goal - progress) / max(1, route.length) * route.movingSeconds + 1)
        case .wait: target = isOverdue ? nil : now < (leg?.firstRunner ?? now) ? leg?.firstRunner : spot.map { race.window(at: $0.metres).upperBound.addingTimeInterval(60) }
        case .finished: target = nil
        }
        if let target, target > now { shift += target.timeIntervalSince(now) }
        await tick()
    }

    // MARK: Actions of the supporter

    private func act(_ change: (inout RaceDaySession) -> Void) async {
        guard var s = race.session else { return }
        change(&s)
        race.session = s
        if !isPractice { store.save(race) }
        legs = await PlanEngine.shared.check(race)
        if s.phase == .travel { await findRoute() } else { route = nil }
        publish()
    }

    func leave() async {
        departed = now
        await act { $0.depart() }
    }

    func arrive() async { await act { $0.arrive() } }

    func saw() async {
        let time = now, spots = race.spots
        departed = now
        await act { $0.saw(spots, at: time) }
    }

    func skip() async {
        let spots = race.spots
        await act { $0.skip(spots) }
    }

    func undo() async { await act { $0.undo() } }
    func startWas(_ date: Date) async { await act { $0.actualStart = date } }

    func finish() {
        LockScreenService.end()
        AlertService.clear(race: race.id)
    }

    // MARK: Navigation

    var remainingMetres: Double { max(0, (route?.length ?? 0) - progress) }
    var arrival: Date {
        guard let route else { return now }
        return now.addingTimeInterval(route.movingSeconds * remainingMetres / max(1, route.length))
    }

    var spareSeconds: Double { (leg?.firstRunner ?? now).timeIntervalSince(arrival) }
    var step: RouteStep? { route?.nextStep(after: progress) }
    var stepDistance: Double { max(0, (step?.at ?? 0) - progress) }
    var crossingAhead: CourseCrossing? { route?.crossings.first { $0.at > progress - 5 && $0.at < progress + 250 } }
    var isThere: Bool {
        guard session.phase == .travel, let spot else { return false }
        if let position, position.distance(to: race.course.coordinate(at: spot.metres)) < 40 { return true }
        return route != nil && remainingMetres < 25
    }

    /// From which side the runners come, for a supporter who looks at the course.
    var runnersComeFrom: String {
        guard let spot else { return "" }
        if let side = leg?.route?.side { return "from your \(side > 0 ? "left" : "right")" }
        let b = race.course.bearing(at: spot.metres)
        return "from the \(Words.compass((b + 180).truncatingRemainder(dividingBy: 360)))"
    }

    /// After parking, the supporter walks.
    private func mode(_ spot: Spot) -> TravelMode {
        guard let park = route?.steps.first(where: { $0.kind == .park }) else { return route?.mode ?? spot.mode }
        return progress >= park.at ? .walk : spot.mode
    }

    private func findRoute(from here: Coordinate? = nil) async {
        guard let spot else { return }
        isRerouting = here != nil
        defer { isRerouting = false }
        let to = race.course.coordinate(at: spot.metres)
        let known = leg?.route
        // Start at the real position when the supporter is not at the planned place.
        let start = here ?? location.location.flatMap { l in (known?.line.first?.distance(to: l) ?? .infinity) > 80 ? l : nil }
        if let start, !isPractice {
            let car = session.index > 0 ? legs[session.index - 1].route?.parking : nil
            route = await PlanEngine.shared.route(race, from: start, to: to, mode: here == nil ? spot.mode : mode(spot), car: here == nil ? car : nil) ?? known
        } else {
            route = known
        }
        progress = 0
        away = 0
        spoken = []
        beforeClosing = nil
        if departed == nil { departed = now }
    }

    /// The supporter finds a closed road. Close it on the map and find another way.
    func roadIsClosed() async {
        guard let route else { return }
        let ahead = route.coordinate(at: min(route.length, progress + 50))
        guard let road = await PlanEngine.shared.road(race, near: ahead, within: 40) else {
            message = "CheerPlan has no street data here. Go around the closed road"
            return
        }
        let before = (closures: race.closures, route: route, progress: progress, departed: departed)
        race.closures.append(Closure(name: road.name.isEmpty ? "Closed road" : road.name, lines: [road.line]))
        if !isPractice { store.save(race) }
        legs = await PlanEngine.shared.check(race)
        guard let spot else { return }
        // A supporter who is already on the closed road goes back to its start.
        let entry = route.entry(to: road.line, before: progress), goesBack = progress - entry > 10
        let from = goesBack ? route.coordinate(at: entry) : position ?? route.coordinate(at: progress), to = race.course.coordinate(at: spot.metres)
        if let new = await PlanEngine.shared.route(race, from: from, to: to, mode: mode(spot), car: nil) {
            self.route = goesBack ? new.afterReturn(along: route, from: progress, to: entry) : new
            beforeClosing = before
            progress = 0
            departed = now
            spoken = []
            message = "\(goesBack ? "Turn around. " : "")New route around \(road.name.isEmpty ? "the closed road" : road.name)"
            if voice { speech.say(message ?? "") }
        } else {
            beforeClosing = before
            message = "There is no other open route. Go to the next spot, or ask a marshal"
        }
    }

    var canOpenRoad: Bool { beforeClosing != nil }

    /// Undo for a wrong tap on "Road is closed".
    func roadIsOpen() async {
        guard let before = beforeClosing else { return }
        race.closures = before.closures
        if !isPractice { store.save(race) }
        legs = await PlanEngine.shared.check(race)
        route = before.route
        progress = before.progress
        departed = before.departed
        spoken = []
        clearMessage()
    }

    func clearMessage() {
        message = nil
        beforeClosing = nil
    }

    private func speak() {
        guard voice, let route, let step else { return }
        let unit = DistanceUnit(rawValue: UserDefaults.standard.string(forKey: SettingKey.unit) ?? "") ?? .kilometres
        for limit in [300.0, 50.0] where stepDistance <= limit {
            let key = "\(Int(step.at))-\(Int(limit))"
            if limit == 300 && stepDistance < 120 { spoken.insert(key) }
            if !spoken.contains(key) {
                spoken.insert(key)
                let text = step.sentence
                speech.say(limit == 50 ? text : "In \(Words.distance(stepDistance, unit: unit)), \(text.prefix(1).lowercased() + text.dropFirst())")
                return
            }
        }
        if let c = crossingAhead, !spoken.contains("x\(Int(c.at))"), c.at - progress < 120 {
            spoken.insert("x\(Int(c.at))")
            speech.say("You cross the race course. Wait for the marshal or for a gap between the runners.")
        }
        _ = route
    }

    // MARK: Alerts and lock screen

    private func publish() {
        guard !isPractice else { return }
        let unit = DistanceUnit(rawValue: UserDefaults.standard.string(forKey: SettingKey.unit) ?? "") ?? .kilometres
        AlertService.plan(race.alerts(legs, after: .now, unit: unit) { $0.clock }, race: race.id)
        guard let leg, let spot else { return LockScreenService.end() }
        let place = Words.place(spot.metres, of: race.course, unit: unit)
        let trip = "\(spot.mode.label), \(Words.minutes(leg.travelSeconds)) min"
        switch session.phase {
        case .leave, .missed:
            // A lock screen activity lasts eight hours at most.
            guard leg.leaveBy.timeIntervalSinceNow < 4 * 3600 else { return }
            LockScreenService.show(.init(title: "Leave for \(place)", detail: trip, label: "Leave at", date: leg.leaveBy), race: race.name)
        case .travel:
            LockScreenService.show(.init(title: "Go to \(place)", detail: trip, label: "Be there by", date: leg.firstRunner), race: race.name)
        case .wait:
            LockScreenService.show(.init(title: "Look for \(race.runnerNames)", detail: "At \(place)", label: "Expected at", date: leg.firstRunner), race: race.name)
        case .finished: LockScreenService.end()
        }
    }
}
