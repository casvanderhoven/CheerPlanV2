import Accessibility
import CheerPlanKit
import MapKit
import SwiftUI

/// Race day: the map, what to do now, and one main button.
struct RaceDayView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(SettingKey.unit) private var unit = DistanceUnit.local
    @AppStorage(SettingKey.voice) private var voice = true
    @State private var model: RaceDayModel
    @State private var camera = MapCameraPosition.automatic
    @State private var follows = true
    @State private var scale = 5.0
    @State private var showSteps = false
    @State private var changeStart = false
    @State private var actualStart = Date()
    @State private var addTime = false
    @State private var seconds = 0

    init(race: Race, practice: Bool, store: RaceStore) {
        _model = State(initialValue: RaceDayModel(race: race, practice: practice, store: store))
    }

    private var race: Race { model.race }

    var body: some View {
        NavigationStack {
            Group {
                if model.session.phase == .finished { results } else { live }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(t("Close", "Sluit")) {
                        model.stop()
                        dismiss()
                    }
                }
                if model.session.canUndo { ToolbarItem(placement: .topBarTrailing) { Button(t("Undo", "Herstel")) { Task { await model.undo() } } } }
                // Many supporters hear about a late start after they left.
                if model.session.phase != .finished {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu(t("More", "Meer"), systemImage: "ellipsis") {
                            if model.now > model.session.actualStart { Button(t("Add a time", "Voeg een tijd toe"), systemImage: "stopwatch") { addTime = true } }
                            Button(t("The race started late", "De start was later"), systemImage: "clock") { askStart() }
                        }
                    }
                }
            }
        }
        .task {
            await model.begin(voice: voice)
            aim()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                await model.tick()
                seconds += 1
                // While the supporter waits, the map keeps the runner in view.
                if follows, scenePhase == .active, model.session.phase == .travel || model.session.phase == .wait && seconds % 10 == 0 { aim() }
            }
        }
        .onChange(of: model.session.phase) { _, _ in
            follows = true
            aim()
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            model.stop()
        }
        .sheet(isPresented: $showSteps) { steps }
        .sheet(isPresented: $changeStart) { startSheet }
        .sheet(isPresented: $addTime) {
            AddTimeView(race: race, now: model.now) { r, metres, time in Task { await model.addTime(r, at: metres, time: time) } }
        }
        .onChange(of: model.reach?.index) { _, _ in if follows { aim() } }
        .task(id: model.message) {
            guard let text = model.message else { return }
            AccessibilityNotification.Announcement(text).post()
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled { model.clearMessage() }
        }
    }

    private var title: String {
        if model.session.phase == .finished { return t("Results", "Resultaten") }
        if model.reach != nil { return t("Next spot", "Volgende plek") }
        return t("Spot \(model.session.index + 1) of \(race.spots.count)", "Plek \(model.session.index + 1) van \(race.spots.count)")
    }

    private func askStart() {
        actualStart = max(model.session.actualStart, min(model.now, model.session.actualStart.addingTimeInterval(3600)))
        changeStart = true
    }

    private var pass: String { race.runners.count == 1 ? t("passes", "komt langs") : t("pass", "komen langs") }

    private var place: String { model.spot.map { Words.place($0.metres, of: race.course, unit: unit) } ?? "" }

    // MARK: Map

    private var live: some View {
        VStack(spacing: 0) {
            if model.isPractice { practiceBar }
            if model.session.phase == .travel { instruction }
            map
            panel.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Color(.systemBackground))
        }
    }

    private var map: some View {
        Map(position: $camera) {
            CourseLayer(course: race.course, unit: unit, free: model.spot.map { [race.course.coordinate(at: $0.metres)] } ?? [], scale: scale)
            ClosureLayer(closures: race.closures)
            if let route = model.route ?? model.shownLeg?.route { RouteLayer(route: route) }
            if let reach = model.reach {
                Annotation("", coordinate: race.course.coordinate(at: reach.leg.spot.metres).cl) { SpotNumber(number: reach.index + 1, size: 36) }
                if let s = model.spot, let leg = model.leg {
                    Annotation(t("\(Words.span(Words.minutes(-leg.spareSeconds))) too late", "\(Words.span(Words.minutes(-leg.spareSeconds))) te laat"), coordinate: race.course.coordinate(at: s.metres).cl) {
                        SpotNumber(number: model.session.index + 1).opacity(0.45)
                    }
                }
            } else if let s = model.spot {
                Annotation("", coordinate: race.course.coordinate(at: s.metres).cl) { SpotNumber(number: model.session.index + 1, size: 36) }
            }
            if model.session.phase == .wait { runners }
            if model.isPractice, let p = model.position, model.session.phase == .travel {
                Annotation("", coordinate: p.cl) {
                    Circle().fill(Color.way).frame(width: 20, height: 20).overlay(Circle().strokeBorder(.white, lineWidth: 3)).shadow(radius: 2)
                }
            } else { UserAnnotation() }
        }
        .mapControls { MapCompass() }
        .onMapCameraChange { scale = $0.scale(height: 440) }
        .overlay(alignment: .top) { banner }
        .simultaneousGesture(DragGesture().onChanged { _ in follows = false })
        .overlay(alignment: .bottomTrailing) {
            if !follows {
                Button(t("Centre the map", "Centreer de kaart"), systemImage: "location.fill") {
                    follows = true
                    aim()
                }
                .labelStyle(.iconOnly).font(.title3).frame(width: 48, height: 48).background(.regularMaterial, in: .circle).padding(12)
            }
        }
    }

    /// The place where each expected runner should be now. A runner who did not pass is not beyond the spot. The word "about" shows that it is an estimate.
    @MapContentBuilder private var runners: some MapContent {
        ForEach(race.expected) { r in
            if let m = race.position(of: r, at: model.now), m < model.spot?.metres ?? 0 {
                Annotation("", coordinate: race.course.coordinate(at: m).cl) {
                    Circle().fill(Color.runner).frame(width: 20, height: 20).overlay(Circle().strokeBorder(.white, lineWidth: 3)).shadow(radius: 2)
                        .overlay(alignment: .bottom) {
                            Text(t("\(r.name), about \(about(m))", "\(r.name), ongeveer \(about(m))")).font(.caption.weight(.semibold)).fixedSize()
                                .padding(.horizontal, 6).padding(.vertical, 2).background(Color(.systemBackground), in: .rect(cornerRadius: 6)).offset(y: 24)
                        }
                }
            }
        }
    }

    private func about(_ metres: Double) -> String { "\(Int((metres / unit.metres).rounded())) \(unit.short)" }

    /// A message that does not stop the directions. It goes away without a tap.
    @ViewBuilder private var banner: some View {
        if let text = model.message {
            HStack(spacing: 12) {
                Text(text).font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, alignment: .leading)
                if model.canOpenRoad {
                    Button(t("Road is open", "Weg is open")) { Task { await model.roadIsOpen() } }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8).background(.regularMaterial, in: .rect(cornerRadius: 12)).padding(12)
        }
    }

    private func aim() {
        withAnimation(.easeOut(duration: 0.4)) {
            if model.session.phase == .travel, let route = model.route, let p = model.position ?? route.line.first {
                let ahead = route.bearing(at: model.progress)
                camera = .camera(MapCamera(centerCoordinate: p.cl, distance: model.stepDistance < 150 ? 600 : 1100, heading: ahead, pitch: 0))
            } else if let s = model.spot {
                let here = race.course.coordinate(at: s.metres)
                if model.session.phase == .wait {
                    let coming = race.expected.compactMap { race.position(of: $0, at: model.now) }.filter { $0 < s.metres }.map(race.course.coordinate(at:))
                    camera = .region(MapFrame.region([here] + coming, room: 1.6))
                } else {
                    let target = model.reach.map { [race.course.coordinate(at: $0.leg.spot.metres)] } ?? []
                    camera = .region(MapFrame.region((model.shownLeg?.route?.line ?? []) + target + [here], room: 1.5))
                }
            }
        }
    }

    // MARK: Directions

    private var instruction: some View {
        Button {
            if let spot = model.spot, model.route?.mode == .transit { TransitHelp.openMaps(from: nil, to: race.course.coordinate(at: spot.metres)) } else { showSteps = true }
        } label: {
            HStack(spacing: 16) {
                if model.isThere {
                    Image(systemName: "mappin.and.ellipse").font(.largeTitle).frame(width: 48)
                    Text(t("You are at the spot", "Je bent bij de plek")).font(.title2.weight(.semibold))
                } else if model.route?.mode == .transit {
                    Image(systemName: "tram").font(.largeTitle).frame(width: 48)
                    Text(t("See departures in Apple Maps", "Bekijk vertrektijden in Apple Kaarten")).font(.headline)
                } else if let s = model.step {
                    Image(systemName: s.symbol).font(.largeTitle.weight(.semibold)).frame(width: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Words.distance(model.stepDistance, unit: unit)).font(.title.weight(.semibold)).monospacedDigit()
                        Text(s.sentence).font(.headline).fontWeight(.medium).lineLimit(2)
                    }
                } else if model.hasNoRoute {
                    Image(systemName: "map").font(.largeTitle).frame(width: 48)
                    Text(t("No open route found. Use the map", "Geen open route gevonden. Gebruik de kaart")).font(.headline)
                } else { ProgressView().tint(.white) }
                Spacer(minLength: 0)
                Image(systemName: "list.bullet").font(.title3)
            }
            .foregroundStyle(.white).padding(16).frame(maxWidth: .infinity, minHeight: 88)
            // The bar must not go behind the title, because the title is dark.
            .background(Color(red: 0.08, green: 0.08, blue: 0.09), ignoresSafeAreaEdges: [])
        }
        .buttonStyle(.plain).accessibilityHint(t("Shows all directions", "Toont de hele route")).accessibilityIdentifier("instruction")
    }

    private var steps: some View {
        NavigationStack {
            List { if let r = model.route { StepList(route: r, unit: unit) } }
                .navigationTitle(t("Directions", "Route")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(t("Done", "Klaar")) { showSteps = false } } }
        }
    }

    // MARK: What to do now

    @ViewBuilder private var panel: some View {
        switch model.session.phase {
        case .leave, .missed: if let reach = model.reach { reachPanel(reach.leg) } else { leavePanel }
        case .travel: travelPanel
        case .wait: waitPanel
        case .finished: EmptyView()
        }
    }

    private func fact(_ label: String, _ value: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(color)
            Text(label).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The supporter is too late for the current spot, but not for a later one.
    private func reachPanel(_ leg: LegCheck) -> some View {
        let target = Words.place(leg.spot.metres, of: race.course, unit: unit), spare = Words.span(Words.minutes(leg.spareSeconds))
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(t("You are too late for \(place)", "Je bent te laat voor \(place)")).font(.subheadline).foregroundStyle(.secondary)
                Text(t("Go to \(target)", "Ga naar \(target)")).font(.title.weight(.semibold))
                Text(t("\(leg.spot.mode.label) \(Words.minutes(leg.travelSeconds)) min. \(race.runnerNames) should be there at \(leg.firstRunner.clock). You have \(spare) spare.", "\(leg.spot.mode.label) \(Words.minutes(leg.travelSeconds)) min. \(race.runnerNames) komt daar rond \(leg.firstRunner.clock). Je hebt \(spare) over."))
            }
            MainButton(title: t("Start directions", "Start de route")) { Task { await model.goToReach() } }
            Button(t("Try \(place)", "Probeer \(place)")) { Task { await model.leave() } }.frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    private var leavePanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                if model.session.phase == .missed { Text(t("You missed \(race.runnerNames)", "Je hebt \(race.runnerNames) gemist")).font(.subheadline).foregroundStyle(.secondary) }
                Text(headline).font(.title.weight(.semibold)).monospacedDigit()
                if let leg = model.leg, !leg.leaveIsKnown {
                    Text(t("\(race.runnerNames) should be there at \(leg.firstRunner.clock). There is no open route from your start place.", "\(race.runnerNames) komt daar rond \(leg.firstRunner.clock). Er is geen open route vanaf je vertrekpunt."))
                } else if let leg = model.leg {
                    Text(t("\(leg.spot.mode.label) \(Words.minutes(leg.travelSeconds)) min to \(place). \(race.runnerNames) should be there at \(leg.firstRunner.clock).", "\(leg.spot.mode.label) \(Words.minutes(leg.travelSeconds)) min naar \(place). \(race.runnerNames) komt daar rond \(leg.firstRunner.clock)."))
                }
            }
            if model.alertsAreOff {
                Text(t("Notifications are off, so keep an eye on the time here.", "Meldingen staan uit. Houd hier zelf de tijd in de gaten.")).font(.subheadline).foregroundStyle(.secondary)
            }
            MainButton(title: t("Start directions", "Start de route")) { Task { await model.leave() } }
            if model.leg?.status == .impossible {
                Button(t("Skip this spot", "Sla deze plek over")) { Task { await model.skip() } }.frame(maxWidth: .infinity, minHeight: 44)
            }
            if model.session.phase == .leave, model.session.index == 0 {
                Button(t("The race started late", "De start was later")) { askStart() }.frame(maxWidth: .infinity, minHeight: 44)
            }
        }
    }

    /// The answer to "can I still be there?" comes before the time to leave.
    private var headline: String {
        guard let leg = model.leg else { return "" }
        if !leg.leaveIsKnown { return t("No route to \(place)", "Geen route naar \(place)") }
        if leg.status == .impossible { return t("\(Words.span(Words.minutes(-leg.spareSeconds))) too late for \(place)", "\(Words.span(Words.minutes(-leg.spareSeconds))) te laat voor \(place)") }
        return wait(until: leg.leaveBy)
    }

    /// A supporter can open race day before the day of the race.
    private func isToday(_ date: Date) -> Bool { Calendar.current.isDate(date, inSameDayAs: model.now) }

    private func wait(until date: Date?) -> String {
        guard let date else { return "" }
        let s = date.timeIntervalSince(model.now)
        if s <= 0 { return t("Leave now", "Vertrek nu") }
        if !isToday(date) { return t("Leave on \(date.shortDay), \(date.clock)", "Vertrek op \(date.shortDay), \(date.clock)") }
        return s < 3600 ? t("Leave in \(max(1, Words.minutes(from: model.now, to: date))) min", "Vertrek over \(max(1, Words.minutes(from: model.now, to: date))) min") : t("Leave at \(date.clock)", "Vertrek om \(date.clock)")
    }

    private var travelPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let c = model.crossingAhead, !model.isThere {
                Label(t("Cross the course in \(Words.distance(max(0, c.at - model.progress), unit: unit)). Wait for a gap between the runners", "Steek over \(Words.distance(max(0, c.at - model.progress), unit: unit)) het parcours over. Wacht op ruimte tussen de lopers"), systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.medium)).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.yellow.opacity(0.3), in: .rect(cornerRadius: 10))
            }
            if model.location.denied && !model.isPractice {
                Text(t("Location is off. Allow it in the Settings app to follow the directions", "Locatie staat uit. Sta die toe in de app Instellingen om de route te volgen")).font(.subheadline)
            }
            HStack {
                fact(t("You arrive", "Jij komt aan"), model.arrival.clock)
                fact("\(race.runnerNames) \(pass)", model.leg.map { isToday($0.firstRunner) ? $0.firstRunner.clock : $0.firstRunner.shortDay } ?? "")
                fact(model.spareSeconds < 0 ? t("Too late", "Te laat") : t("Spare", "Over"), Words.span(abs(Words.minutes(from: model.arrival, to: model.leg?.firstRunner ?? model.now))), color: model.spareSeconds < 0 ? .red : .primary)
            }
            MainButton(title: t("I am at the spot", "Ik ben bij de plek")) { Task { await model.arrive() } }
            HStack(spacing: 12) {
                if model.route?.mode != .transit { Button(t("Road is closed", "Weg is dicht"), systemImage: "minus.circle") { Task { await model.roadIsClosed() } }.frame(maxWidth: .infinity, minHeight: 44) }
                if model.spareSeconds < 0 { Button(t("Skip this spot", "Sla deze plek over")) { Task { await model.skip() } }.frame(maxWidth: .infinity, minHeight: 44) }
            }
        }
    }

    private var waitPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                if model.isOverdue {
                    Text(t("\(expected) \(race.expected.count == 1 ? "is" : "are") later than expected", "\(expected) \(race.expected.count == 1 ? "is" : "zijn") later dan verwacht")).font(.title.weight(.semibold))
                    if let next = model.nextLeg {
                        Text(next.status == .impossible ? t("You are now too late for the next spot, so you can also stay here.", "Je bent nu te laat voor de volgende plek. Je kunt dus ook hier blijven.")
                             : next.leaveBy > model.now ? t("You can wait until \(next.leaveBy.clock) and still reach the next spot.", "Je kunt wachten tot \(next.leaveBy.clock) en nog op tijd bij de volgende plek zijn.") : t("Leave now to reach the next spot.", "Vertrek nu om de volgende plek te halen."))
                    } else { Text(t("This is your last spot, so you can stay.", "Dit is je laatste plek. Je kunt dus blijven.")) }
                } else if let s = model.spot {
                    let w = race.window(at: s.metres)
                    let first = race.expected.map { race.arrival(of: $0, at: s.metres) }.min() ?? model.now
                    Text(first.timeIntervalSince(model.now) > 60 ? t("Look for \(expected) in \(Words.span(Words.minutes(from: model.now, to: first)))", "\(expected) komt over \(Words.span(Words.minutes(from: model.now, to: first)))") : t("Look for \(expected) now", "Let nu op \(expected)")).font(.title.weight(.semibold)).monospacedDigit()
                    Text(t("Between \(w.lowerBound.clock) and \(w.upperBound.clock), \(model.runnersComeFrom).", "Tussen \(w.lowerBound.clock) en \(w.upperBound.clock), \(model.runnersComeFrom)."))
                }
            }
            if let r = race.expected.first, model.now > model.session.actualStart {
                HStack(spacing: 12) {
                    Text(source(r)).font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    Button(t("Add a time", "Voeg een tijd toe")) { addTime = true }.font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }
            }
            // Each runner has their own button, because they do not run together. The first expected runner is on top.
            ForEach(race.expected.sorted { race.arrival(of: $0, at: model.spot?.metres ?? 0) < race.arrival(of: $1, at: model.spot?.metres ?? 0) }) { r in
                MainButton(title: t("I saw \(r.name)", "Ik zag \(r.name)")) { Task { await model.saw(r) } }
            }
            Button(race.spots.count > model.session.index + 1 ? t("I missed \(expected), go to the next spot", "\(expected) gemist, ga naar de volgende plek") : t("I missed \(expected)", "\(expected) gemist")) { Task { await model.skip() } }
                .frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    /// Where the estimate comes from, so that the supporter knows how much to trust it.
    private func source(_ r: Runner) -> String {
        guard let last = model.session.times(of: r.id).last(where: { $0.time <= model.now }) else { return t("Estimate from the start time", "Schatting vanaf de starttijd") }
        let place = Words.place(last.metres, of: race.course, unit: unit)
        return t("Estimate from \(place), \(last.time.clock)", "Schatting vanaf \(place), \(last.time.clock)")
    }

    private var expected: String { Race.names(race.expected) }

    private var practiceBar: some View {
        HStack {
            Text(t("Practice, \(model.now.clock)", "Oefening, \(model.now.clock)")).font(.subheadline.weight(.medium)).monospacedDigit()
            Spacer()
            Button(t("Skip ahead", "Vooruit"), systemImage: "forward.fill") { Task { await model.skipAhead(); if follows { aim() } } }.font(.subheadline.weight(.medium))
        }
        .padding(.horizontal, 16).frame(height: 44).background(Color(.secondarySystemBackground))
    }

    private var startSheet: some View {
        NavigationStack {
            Form {
                DatePicker(t("The race started at", "De start was om"), selection: $actualStart, displayedComponents: .hourAndMinute)
                Section { Text(t("CheerPlan corrects all times of the day.", "CheerPlan past alle tijden van de dag aan.")).foregroundStyle(.secondary) }
            }
            .navigationTitle(t("Start time", "Starttijd")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(t("Cancel", "Annuleer")) { changeStart = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("Save", "Bewaar")) {
                        changeStart = false
                        Task { await model.startWas(actualStart) }
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: Results

    private var results: some View {
        List {
            Section {
                ForEach(race.runners) { r in
                    let seen = model.session.sightings(of: r.id).count
                    Text(t("You saw \(r.name) \(seen) \(seen == 1 ? "time" : "times")", "Je zag \(r.name) \(seen) keer")).font(.title.weight(.semibold)).padding(.vertical, 8)
                }
            }
            Section {
                ForEach(Array(model.session.results.enumerated()), id: \.offset) { i, r in
                    HStack(spacing: 12) {
                        SpotNumber(number: i + 1, result: r.seenAt == nil ? .missed : .seen)
                        Text(Words.mark(r.metres, of: race.course, unit: unit))
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            ForEach(race.runners) { p in
                                Text((race.runners.count > 1 ? p.name + " " : "") + (r.time(of: p.id)?.clock ?? t("missed", "gemist"))).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            MainButton(title: t("Done", "Klaar")) {
                if !model.isPractice { model.finish() }
                dismiss()
            }
            .padding(16).background(.bar)
        }
    }
}
