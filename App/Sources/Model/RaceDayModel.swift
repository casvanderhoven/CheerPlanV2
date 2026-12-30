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
    /// True when the supporter must go to a spot and no route exists.
    private(set) var hasNoRoute = false
    private(set) var message: String?
    /// The supporter refused alerts, so the app must say that no reminder comes.
    private(set) var alertsAreOff = false
    let isPractice: Bool
    let location = LocationService()

    @ObservationIgnored private let store: RaceStore
    @ObservationIgnored private let speech = SpeechService()
    @ObservationIgnored private var shift: TimeInterval = 0
    @ObservationIgnored private var departed: Date?
    @ObservationIgnored private var watcher = RouteWatcher()
    @ObservationIgnored private var lastFix: LocationService.Fix?
    /// When the voice gave each instruction. A new route must not repeat the last sentence.
    @ObservationIgnored private var spoken: [String: Date] = [:]
    @ObservationIgnored private var lockScreenStep: RouteStep?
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
    /// The current trip. After a missed spot or a late departure, the real time decides if it is still possible.
    var leg: LegCheck? {
        guard legs.indices.contains(session.index) else { return nil }
        let leg = legs[session.index]
        return session.phase == .missed || session.phase == .leave && now > leg.leaveBy ? leg.leaving(at: now) : leg
    }

    /// The first later spot that is still possible, when the supporter is too late for the current one.
    private(set) var reach: (index: Int, leg: LegCheck)?
    @ObservationIgnored private var reachChecked = Date.distantPast

    private func findReach() async {
        guard session.phase == .leave || session.phase == .missed, let leg, leg.status == .impossible,
              let here = (isPractice ? nil : location.location) ?? leg.route?.line.first ?? race.home?.coordinate else {
            reach = nil
            return
        }
        reachChecked = now
        let index = session.index, found = await PlanEngine.shared.reachable(race, from: here, at: now)
        // The supporter can tap during the search.
        guard session.index == index, session.phase == .leave || session.phase == .missed else { return }
        reach = found.flatMap { $0.index > index ? $0 : nil }
    }

    /// The trip on the screen: the current one, or the first one that is still possible.
    var shownLeg: LegCheck? { reach?.leg ?? leg }

    /// The trip after this spot, for a supporter who leaves now.
    var nextLeg: LegCheck? { legs.indices.contains(session.index + 1) ? legs[session.index + 1].leaving(at: now) : nil }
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
            alertsAreOff = await !AlertService.ask()
        }
        if session.phase == .travel { await findRoute() }
        location.navigate(session.phase == .travel && !isPractice)
        publish()
        await checkClosures()
    }

    /// The last official closures, before the supporter leaves.
    private func checkClosures() async {
        guard !isPractice, session.phase != .travel, RaceStore.needsCheck(race),
              let found = try? await PlanEngine.shared.officialClosures(race) else { return }
        found.add(to: &race)
        store.save(race)
        legs = await PlanEngine.shared.check(race)
        publish()
    }

    /// Called each second while the screen is visible.
    func tick() async {
        now = Date().addingTimeInterval(shift)
        if session.phase == .leave || session.phase == .missed, abs(now.timeIntervalSince(reachChecked)) > 20 { await findReach() }
        guard session.phase == .travel, let route else { return }
        if isPractice {
            progress = route.metres(after: now.timeIntervalSince(departed ?? now))
            position = route.coordinate(at: progress)
            return
        }
        // Each position counts one time. An old position does not mean that the supporter left the route.
        guard let fix = location.fix, fix != lastFix else { return }
        lastFix = fix
        position = fix.place
        let p = route.progress(of: fix.place, after: progress)
        if p.offset < 45 { progress = p.metres }
        // A metro does not follow the line on the map.
        if route.mode != .transit, watcher.needsRoute(at: fix.place, offset: p.offset, accuracy: fix.accuracy, time: fix.time), !isRerouting { await findRoute(from: fix.place) }
        speak()
        if step != lockScreenStep { publish(alerts: false) }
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
            target = (departed ?? now).addingTimeInterval(route.elapsed(at: goal) + 1)
        case .wait: target = isOverdue ? now.addingTimeInterval(600) : now < (leg?.firstRunner ?? now) ? leg?.firstRunner : spot.map { race.window(at: $0.metres).upperBound.addingTimeInterval(60) }
        case .finished: target = nil
        }
        if let target, target > now { shift += target.timeIntervalSince(now) }
        await tick()
    }

    // MARK: Actions of the supporter

    private func act(keepsRoute: Bool = false, _ change: (inout RaceDaySession) -> Void) async {
        guard var s = race.session else { return }
        change(&s)
        race.session = s
        if !isPractice { store.save(race) }
        legs = await PlanEngine.shared.check(race)
        // A new time of the runner does not change the way to the spot.
        if keepsRoute, s.phase == .travel, route != nil { return publish() }
        route = nil
        hasNoRoute = false
        spoken = [:]
        reach = nil
        if s.phase == .travel { await findRoute() } else { await findReach() }
        location.navigate(s.phase == .travel && !isPractice)
        publish()
    }

    func leave() async {
        departed = now
        await act { $0.depart() }
    }

    func arrive() async {
        let car = route?.mode == .drive ? route?.parking : nil
        let spot = spot
        await act { $0.arrive(at: spot, car: car) }
    }

    /// Go directly to the first spot that is still possible.
    func goToReach() async {
        guard let target = reach?.index else { return }
        let spots = race.spots
        departed = now
        await act { $0.go(to: target, spots) }
    }

    func addTime(_ runner: Runner, at metres: Double, time: Date) async { await act(keepsRoute: true) { $0.report(runner.id, at: metres, time: time) } }

    func saw(_ runner: Runner) async {
        let time = now, race = race
        departed = now
        await act { $0.saw(runner.id, of: race, at: time) }
    }

    func skip() async {
        let spots = race.spots
        departed = now
        await act { $0.skip(spots) }
    }

    func undo() async { await act { $0.undo() } }
    func startWas(_ date: Date) async { await act { $0.started(at: date) } }

    func finish() {
        LockScreenService.end()
        AlertService.clear(race: race.id)
    }

    // MARK: Navigation

    var remainingMetres: Double { max(0, (route?.length ?? 0) - progress) }
    var arrival: Date {
        guard let route else { return now }
        return now.addingTimeInterval(route.remainingSeconds(from: progress))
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
        if let side = leg?.route?.side { return t("from your \(side > 0 ? "left" : "right")", "van \(side > 0 ? "links" : "rechts")") }
        let b = race.course.bearing(at: spot.metres)
        return t("from the \(Words.compass((b + 180).truncatingRemainder(dividingBy: 360)))", "uit het \(Words.compass((b + 180).truncatingRemainder(dividingBy: 360)))")
    }

    /// After parking, the supporter walks. Before that, a new route starts at the car.
    private func travel(_ spot: Spot) -> (mode: TravelMode, car: Coordinate?) {
        let planned = session.car ?? (session.index > 0 ? legs[..<min(session.index, legs.count)].last { $0.route?.parking != nil }?.route?.parking : nil)
        guard let route else { return (spot.mode, spot.mode == .drive ? planned : nil) }
        guard route.mode == .drive else { return (route.mode, nil) }
        if progress >= route.parkAt ?? .infinity { return (.walk, nil) }
        return (.drive, progress < route.carAt ?? 0 ? planned : nil)
    }

    private func findRoute(from here: Coordinate? = nil) async {
        guard let spot else { return }
        isRerouting = here != nil
        defer { isRerouting = false }
        let to = race.course.coordinate(at: spot.metres)
        let known = legs.indices.contains(session.index) ? legs[session.index].route : nil
        // Start at the real position when the supporter is not at the planned place.
        let start = here ?? location.location.flatMap { l in (known?.line.first?.distance(to: l) ?? .infinity) > 80 ? l : nil }
        if let start, !isPractice, spot.mode != .transit {
            let how = travel(spot)
            let new = await PlanEngine.shared.route(race, from: start, to: to, mode: how.mode, car: how.car)
            if new == nil, here != nil {
                // Keep the old route on the screen, and try again later.
                watcher.started(at: start, offset: 0, time: .now)
                return
            }
            route = new ?? known
        } else {
            route = known
        }
        hasNoRoute = route == nil
        progress = 0
        let from = here ?? location.location
        watcher.started(at: here, offset: from.flatMap { route?.progress(of: $0).offset } ?? 0, time: .now)
        beforeClosing = nil
        if departed == nil { departed = now }
        if spot.mode == .transit, !isPractice, let from = start ?? known?.line.first { Task { await useRealTime(from, to) } }
    }

    /// The travel time of a metro that leaves now. The plan stays on the screen until this time arrives.
    private func useRealTime(_ from: Coordinate, _ to: Coordinate) async {
        let index = session.index
        guard let seconds = await TransitTimes.shared.now(from: from, to: to), session.index == index, session.phase == .travel, route?.mode == .transit else { return }
        route = .estimate(from: from, to: to, mode: .transit, own: seconds)
        progress = 0
        departed = now
        publish()
    }

    /// The supporter finds a closed road. Close it on the map and find another way.
    func roadIsClosed() async {
        guard let route else { return }
        let ahead = route.coordinate(at: min(route.length, progress + 50))
        guard let road = await PlanEngine.shared.road(race, near: ahead, within: 40) else {
            message = t("CheerPlan has no street data here. Go around the closed road", "CheerPlan heeft hier geen stratenkaart. Ga om de afgesloten weg heen")
            return
        }
        let before = (closures: race.closures, route: route, progress: progress, departed: departed)
        race.closures.append(Closure(name: road.name.isEmpty ? t("Closed road", "Afgesloten weg") : road.name, lines: [road.line]))
        if !isPractice { store.save(race) }
        legs = await PlanEngine.shared.check(race)
        guard let spot else { return }
        let how = travel(spot)
        // A supporter who is already on the closed road goes back to its start.
        let entry = route.entry(to: road.line, before: progress), goesBack = progress - entry > 10
        let from = goesBack ? route.coordinate(at: entry) : position ?? route.coordinate(at: progress), to = race.course.coordinate(at: spot.metres)
        if let new = await PlanEngine.shared.route(race, from: from, to: to, mode: how.mode, car: how.car) {
            self.route = goesBack ? new.afterReturn(along: route, from: progress, to: entry) : new
            beforeClosing = before
            progress = 0
            departed = now
            watcher.started(at: position, offset: 0, time: .now)
            message = t("\(goesBack ? "Turn around. " : "")New route around \(road.name.isEmpty ? "the closed road" : road.name)", "\(goesBack ? "Keer om. " : "")Nieuwe route om \(road.name.isEmpty ? "de afgesloten weg" : road.name) heen")
            if voice { speech.say(message ?? "") }
        } else {
            beforeClosing = before
            message = t("There is no other open route. Go to the next spot, or ask a marshal", "Er is geen andere open route. Ga naar de volgende plek, of vraag een verkeersregelaar")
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
        clearMessage()
    }

    func clearMessage() {
        message = nil
        beforeClosing = nil
    }

    private func speak() {
        guard voice, let step else { return }
        let unit = DistanceUnit(rawValue: UserDefaults.standard.string(forKey: SettingKey.unit) ?? "") ?? .local
        for limit in [300.0, 50.0] where stepDistance <= limit {
            let key = "\(step.coordinate)-\(Int(limit))"
            if limit == 300 && stepDistance < 120 { spoken[key] = now }
            // The same corner after some minutes is a new visit.
            if now.timeIntervalSince(spoken[key] ?? .distantPast) > 180 {
                spoken[key] = now
                let text = step.sentence
                speech.say(limit == 50 ? text : t("In \(Words.distance(stepDistance, unit: unit)), \(text.prefix(1).lowercased() + text.dropFirst())", "Over \(Words.distance(stepDistance, unit: unit)): \(text.prefix(1).lowercased() + text.dropFirst())"))
                return
            }
        }
        if let c = crossingAhead, now.timeIntervalSince(spoken["x\(c.coordinate)"] ?? .distantPast) > 180, c.at - progress < 120 {
            spoken["x\(c.coordinate)"] = now
            speech.say(t("You cross the race course. Wait for the marshal or for a gap between the runners.", "Je steekt het parcours over. Wacht op de verkeersregelaar of op ruimte tussen de lopers."))
        }
    }

    // MARK: Alerts and lock screen

    private func publish(alerts: Bool = true) {
        guard !isPractice else { return }
        lockScreenStep = step
        let unit = DistanceUnit(rawValue: UserDefaults.standard.string(forKey: SettingKey.unit) ?? "") ?? .local
        if alerts { AlertService.plan(race.alerts(legs, after: .now, unit: unit) { $0.clock }, race: race.id) }
        guard let leg = shownLeg else { return LockScreenService.end() }
        let spot = leg.spot
        let place = Words.place(spot.metres, of: race.course, unit: unit)
        let trip = "\(spot.mode.label), \(Words.minutes(leg.travelSeconds)) min"
        switch session.phase {
        case .leave, .missed:
            // A lock screen activity lasts eight hours at most.
            guard leg.leaveIsKnown, leg.leaveBy.timeIntervalSinceNow < 4 * 3600 else { return }
            LockScreenService.show(.init(title: t("Leave for \(place)", "Vertrek naar \(place)"), detail: trip, label: t("Leave at", "Vertrek om"), date: leg.leaveBy), race: race.name)
        case .travel:
            // The next instruction is visible without unlocking the iPhone.
            let next = step.map { $0.kind == .arrive ? t("Go to \(place)", "Ga naar \(place)") : $0.sentence } ?? t("Go to \(place)", "Ga naar \(place)")
            LockScreenService.show(.init(title: next, detail: t("To \(place)", "Naar \(place)"), label: t("Be there by", "Wees er om"), date: leg.firstRunner), race: race.name)
        case .wait:
            LockScreenService.show(.init(title: t("Look for \(Race.names(race.expected))", "Let op \(Race.names(race.expected))"), detail: t("At \(place)", "Bij \(place)"), label: t("Expected at", "Verwacht om"), date: leg.firstRunner), race: race.name)
        case .finished: LockScreenService.end()
        }
    }
}
