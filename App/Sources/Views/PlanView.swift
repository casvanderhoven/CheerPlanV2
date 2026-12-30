import CheerPlanKit
import MapKit
import SwiftUI

/// The plan of one race: a real map, and the day as a list in the order in which it happens.
struct PlanView: View {
    @Environment(RaceStore.self) private var store
    @Environment(\.openURL) private var openURL
    @AppStorage(SettingKey.unit) private var unit = DistanceUnit.local
    let id: UUID

    @State private var legs: [LegCheck] = []
    @State private var streets: [UUID: String] = [:]
    /// The time at which the runners pass the same spot again, when the supporter can stay there.
    @State private var again: [UUID: Date] = [:]
    @State private var streetState = PlanEngine.Streets.ready
    @State private var camera = MapCameraPosition.automatic
    @State private var sheet: Sheet?
    @State private var day: Day?
    @State private var directions: LegCheck?
    @State private var scale = 50.0
    @State private var alertsAreOff = false
    @State private var asking = false

    enum Sheet: Identifiable {
        case spot(UUID), map, roads, share, details
        var id: String {
            switch self {
            case .spot(let id): "spot-\(id)"
            case .map: "map"
            case .roads: "roads"
            case .share: "share"
            case .details: "details"
            }
        }
    }

    enum Day: String, Identifiable {
        case real, practice
        var id: String { rawValue }
    }

    var body: some View {
        if let race = store.race(id) { content(race) } else { ContentUnavailableView(t("This race is not available", "Deze wedstrijd is er niet"), systemImage: "figure.run") }
    }

    private func content(_ race: Race) -> some View {
        List {
            Section {
                Button { sheet = .map } label: { overview(race) }.buttonStyle(.plain).listRowInsets(EdgeInsets())
                    .accessibilityLabel(t("Open the map", "Open de kaart")).accessibilityIdentifier("open-map")
            }
            if streetState != .ready { noStreets(race) }
            Section {
                if let home = race.home, let first = legs.first, first.leaveIsKnown {
                    row(time: first.leaveBy, icon: AnyView(Image(systemName: "house").frame(width: 28))) {
                        Text(t("Leave \(home.name)", "Vertrek vanaf \(home.name)"))
                    }
                }
                ForEach(Array(legs.enumerated()), id: \.element.id) { i, leg in
                    if leg.route != nil || i > 0 || race.home != nil { trip(leg, race) }
                    Button { sheet = .spot(leg.spot.id) } label: { spot(i, leg, race) }.accessibilityIdentifier("spot-\(i + 1)")
                    if let time = again[leg.spot.id] {
                        Button { sheet = .spot(leg.spot.id) } label: {
                            row(time: nil, icon: AnyView(Image(systemName: "arrow.uturn.backward").frame(width: 28))) {
                                Text(t("\(race.runnerNames) \(race.runners.count == 1 ? "passes" : "pass") here again at \(time.clock). Stay instead?", "\(race.runnerNames) \(race.runners.count == 1 ? "komt" : "komen") hier om \(time.clock) nog een keer langs. Liever blijven?")).font(.subheadline)
                            }
                        }
                        .foregroundStyle(Color.accentColor)
                    }
                }
                Button(t("Add a spot", "Voeg een plek toe"), systemImage: "plus") { sheet = .map }
            } header: { Text(headline(race)) }
            Section {
                Button(t("Closed roads", "Afgesloten wegen"), systemImage: "minus.circle") { sheet = .roads }
                    .badge(race.closedCount)
                Button(t("Runners, start time and start place", "Lopers, starttijd en vertrekpunt"), systemImage: "slider.horizontal.3") { sheet = .details }
                // Before the day itself, practice is the main button at the bottom.
                if isDay(race) { Button(t("Practice race day", "Oefen de wedstrijddag"), systemImage: "play") { day = .practice }.disabled(race.spots.isEmpty) }
            } footer: {
                if !race.hasOfficialClosures {
                    Text(t("We don't have the road closures for this race. Check the race website and add closed roads yourself.", "We hebben de wegafsluitingen van deze wedstrijd niet. Kijk op de website van de wedstrijd en voeg zelf de afgesloten wegen toe."))
                }
            }
        }
        .navigationTitle(race.name).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(t("Share", "Deel"), systemImage: "square.and.arrow.up") { sheet = .share } } }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                UndoBar()
                bottom(race).padding(16).background(.bar)
            }
        }
        .task(id: Version(race: race, streets: store.streetVersion[id] ?? 0)) { await update(race) }
        .onChange(of: race.course, initial: true) { camera = .region(MapFrame.region(race.course.points + (race.home.map { [$0.coordinate] } ?? []))) }
        .task(id: race.start) { if RaceStore.needsCheck(race) { await store.checkClosures(race.id) } }
        .sheet(item: $sheet) { s in
            switch s {
            case .spot(let spot): SpotSheet(raceID: id, spotID: spot)
            case .map: RaceMapView(raceID: id)
            case .roads: ClosedRoadsView(raceID: id)
            case .share: ShareView(race: race)
            case .details: RaceDetailsView(race: race)
            }
        }
        .alert(t("Notifications are off", "Meldingen staan uit"), isPresented: $alertsAreOff) {
            Button(t("Open Settings", "Open Instellingen")) { if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) } }
            Button(t("Not now", "Niet nu"), role: .cancel) {}
        } message: { Text(t("Turn them on for CheerPlan and we can remind you when to leave.", "Zet ze aan voor CheerPlan, dan herinneren we je aan het vertrek.")) }
        .sheet(item: $directions) { leg in DirectionsView(race: race, leg: leg) }
        .fullScreenCover(item: $day) { d in RaceDayView(race: race, practice: d == .practice, store: store) }
    }

    /// Race day starts at most one day before the race. An early start by accident gives wrong alerts.
    private func isDay(_ race: Race) -> Bool { race.session != nil || race.start.timeIntervalSinceNow < 86_400 }

    private func mainTitle(_ race: Race) -> String {
        if !isDay(race) { return t("Practice race day", "Oefen de wedstrijddag") }
        return race.session == nil ? t("Start race day", "Start de wedstrijddag") : race.session?.phase == .finished ? t("See the results", "Bekijk de resultaten") : t("Continue race day", "Ga verder met de wedstrijddag")
    }

    /// Before the day itself, the supporter can ask for a reminder. Only then does iOS ask for permission.
    @ViewBuilder private func bottom(_ race: Race) -> some View {
        if !isDay(race), let alert = race.reminder(legs, time: { $0.clock }) {
            VStack(spacing: 4) {
                if race.reminder == true {
                    Label(t("We'll remind you at \(alert.date.clock)", "We herinneren je om \(alert.date.clock)"), systemImage: "bell").font(.headline)
                        .foregroundStyle(.green).frame(maxWidth: .infinity, minHeight: 52)
                } else {
                    // iOS can need some seconds before it asks for permission.
                    MainButton(title: t("Remind me when to leave", "Herinner me aan het vertrek")) { Task { await remind(race) } }
                        .disabled(asking).overlay(alignment: .trailing) { if asking { ProgressView().padding(.trailing, 20) } }
                }
                Button(mainTitle(race)) { day = .practice }.frame(maxWidth: .infinity, minHeight: 44)
            }
        } else {
            MainButton(title: mainTitle(race)) { day = isDay(race) ? .real : .practice }.disabled(race.spots.isEmpty)
        }
    }

    private func remind(_ race: Race) async {
        asking = true
        defer { asking = false }
        guard await AlertService.ask() else { return alertsAreOff = true }
        guard var now = store.race(id) else { return }
        now.reminder = true
        store.save(now)
    }

    private struct Version: Equatable {
        let race: Race, streets: Int
    }

    private func headline(_ race: Race) -> String {
        // The first calculation needs a moment. Do not say "0 times" before the answer is known.
        if legs.isEmpty { return race.spots.isEmpty ? t("No spots yet", "Nog geen plekken") : t("Your plan", "Jouw plan") }
        let n = legs.filter { $0.status != .impossible }.count
        return t("You'll see \(race.runnerNames) \(n) \(n == 1 ? "time" : "times")", "Je ziet \(race.runnerNames) \(n) keer")
    }

    private func overview(_ race: Race) -> some View {
        Map(position: $camera, interactionModes: []) {
            CourseLayer(course: race.course, unit: unit, free: race.spots.map { race.course.coordinate(at: $0.metres) }, scale: scale)
            ClosureLayer(closures: race.closures)
            ForEach(legs.filter { $0.route != nil }) { RouteLayer(route: $0.route!, thin: true) }
            SpotLayer(race: race, scale: scale)
        }
        .onMapCameraChange { scale = $0.scale(height: 300) }
        .frame(height: 300)
        .allowsHitTesting(false)
        .overlay(alignment: .bottomTrailing) {
            Label(t("Open map", "Open kaart"), systemImage: "arrow.up.left.and.arrow.down.right").font(.subheadline.weight(.medium))
                .padding(.horizontal, 12).frame(height: 36).background(.regularMaterial, in: .rect(cornerRadius: 10)).padding(12)
        }
        .contentShape(.rect)
    }

    private func row(time: Date?, icon: AnyView, @ViewBuilder text: () -> some View) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ClockText(time: time).foregroundStyle(.secondary)
            icon
            text()
            Spacer(minLength: 0)
        }
    }

    private func spot(_ i: Int, _ leg: LegCheck, _ race: Race) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ClockText(time: leg.firstRunner).font(.body.weight(.semibold))
            SpotNumber(number: i + 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(t("\(race.runnerNames) at \(Words.place(leg.spot.metres, of: race.course, unit: unit))", "\(race.runnerNames) bij \(Words.place(leg.spot.metres, of: race.course, unit: unit))")).font(.body.weight(.semibold))
                if let street = streets[leg.spot.id], !street.isEmpty { Text(street).font(.subheadline).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .foregroundStyle(Color.primary)
        .contentShape(.rect)
    }

    private func trip(_ leg: LegCheck, _ race: Race) -> some View {
        Button {
            if leg.status == .impossible { sheet = .spot(leg.spot.id) } else { directions = leg }
        } label: {
            HStack(alignment: .center, spacing: 12) {
                ClockText(time: leg.free == nil ? nil : leg.leaveBy).foregroundStyle(Color.secondary)
                Image(systemName: leg.spot.mode.icon).foregroundStyle(Color.accentColor).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(leg.route == nil ? t("No open route", "Geen open route") : t("\(leg.spot.mode.label) \(leg.route!.isEstimate ? "about " : "")\(Words.minutes(leg.travelSeconds)) min", "\(leg.spot.mode.label) \(leg.route!.isEstimate ? "ongeveer " : "")\(Words.minutes(leg.travelSeconds)) min"))
                        .foregroundStyle(Color.primary)
                    if leg.free != nil, leg.route != nil {
                        Text(leg.words).font(.subheadline)
                            .foregroundStyle(leg.status == .impossible ? Color.red : leg.status == .tight ? Color.orange : Color.secondary)
                    }
                }
                Spacer(minLength: 0)
                Text(leg.status == .impossible ? t("Fix", "Los op") : t("Directions", "Route")).font(.subheadline.weight(.medium)).foregroundStyle(leg.status == .impossible ? Color.red : Color.accentColor)
            }
            .contentShape(.rect)
        }
    }

    @ViewBuilder private func noStreets(_ race: Race) -> some View {
        if store.gettingStreets.contains(id) {
            Section {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(t("Getting the streets", "Straten ophalen"))
                    Spacer()
                    Button(t("Stop", "Stop")) { store.stopStreets(id) }
                }
            } footer: { Text(streetState == .missing ? t("Travel times are estimates until the streets arrive. You can already look at the plan.", "Reistijden zijn schattingen tot de straten er zijn. Je kunt het plan al bekijken.") : t("The route from your start place comes when the streets arrive.", "De route vanaf je vertrekpunt komt als de straten er zijn.")) }
        } else {
            Section {
                Button(t("Get the streets", "Haal de straten op"), systemImage: "arrow.down.circle") { store.getStreets(id) }
            } header: {
                if store.streetsFailed.contains(id) { Text(t("The streets did not arrive", "De straten zijn niet binnengekomen")) }
            } footer: {
                Text(streetState == .missing ? t("Without the streets, travel times are estimates and there are no directions.", "Zonder de straten zijn reistijden schattingen en is er geen routebeschrijving.")
                     : t("The streets around your start place are not on this iPhone, so there is no route to the first spot.", "De straten rond je vertrekpunt staan niet op deze iPhone. Daarom is er geen route naar de eerste plek."))
            }
        }
    }

    private func update(_ race: Race) async {
        streetState = await PlanEngine.shared.streetState(race)
        legs = await PlanEngine.shared.check(race)
        if race.reminder == true, race.session == nil { AlertService.plan(race.reminder(legs) { $0.clock }.map { [$0] } ?? [], race: race.id) }
        streets = await PlanEngine.shared.streets(race)
        var found: [UUID: Date] = [:]
        for (i, s) in race.spots.enumerated() {
            if let change = await PlanEngine.shared.staying(at: i, in: race) { found[s.id] = change.trip.firstRunner }
        }
        guard !Task.isCancelled else { return }
        again = found
        // The new times change the race, and then this function runs again.
        await store.updateTransit(id)
        // A race from a friend, or a race of which the download stopped with the app, gets its streets now.
        if streetState != .ready, !store.streetsFailed.contains(id), race.start > .now.addingTimeInterval(-86_400) { store.getStreets(id) }
    }
}

/// All instructions of one trip, with the route on the map.
struct DirectionsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingKey.unit) private var unit = DistanceUnit.local
    let race: Race
    let leg: LegCheck

    var body: some View {
        NavigationStack {
            List {
                if let route = leg.route {
                    Map(initialPosition: .region(MapFrame.region(route.line, room: 1.4))) {
                        CourseLayer(course: race.course, unit: unit)
                        ClosureLayer(closures: race.closures)
                        RouteLayer(route: route)
                        Annotation(t("Spot", "Plek"), coordinate: race.course.coordinate(at: leg.spot.metres).cl) {
                            SpotNumber(number: (race.spots.firstIndex { $0.id == leg.spot.id } ?? 0) + 1)
                        }
                    }
                    .frame(height: 320).listRowInsets(EdgeInsets())
                    if !route.crossings.isEmpty {
                        Label(t("This route crosses the race course \(route.crossings.count == 1 ? "one time" : "\(route.crossings.count) times"). Wait for a marshal or a gap between the runners.", "Deze route steekt het parcours \(route.crossings.count == 1 ? "één keer" : "\(route.crossings.count) keer") over. Wacht op een verkeersregelaar of op ruimte tussen de lopers."), systemImage: "figure.run")
                            .font(.subheadline)
                    }
                    if route.mode == .transit { TransitHelp(from: route.line.first, to: race.course.coordinate(at: leg.spot.metres), own: route.isEstimate ? nil : leg.spot.own, start: race.start) } else { StepList(route: route, unit: unit) }
                }
            }
            .navigationTitle(t("\(leg.spot.mode.label) to \(Words.place(leg.spot.metres, of: race.course, unit: unit))", "\(leg.spot.mode.label) naar \(Words.place(leg.spot.metres, of: race.course, unit: unit))")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(t("Done", "Klaar")) { dismiss() } } }
        }
    }
}

/// A time in the plan. All times have the same width, so that the numbers of the spots stand below each other.
struct ClockText: View {
    @ScaledMetric(relativeTo: .body) private var width = Date.clockWidth
    let time: Date?

    var body: some View {
        Text(time?.clock ?? "").monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).frame(width: min(width, 120), alignment: .leading)
    }
}

/// Apple Maps gives us the travel time. The lines, stops and departures are only in Apple Maps itself.
struct TransitHelp: View {
    let from: Coordinate?
    let to: Coordinate
    let own: Spot.OwnTime?
    let start: Date

    /// Where the travel time comes from, and how sure it is.
    static func about(_ own: Spot.OwnTime?, start: Date) -> String {
        guard let own else { return t("This is a rough guess, because we couldn't get the time from Apple Maps. You can look the trip up and set the minutes yourself.", "Dit is een ruwe schatting, want we kregen geen reistijd van Apple Kaarten. Je kunt de reis opzoeken en zelf de minuten invullen.") }
        guard let checked = own.checked else { return t("You set this time yourself.", "Je hebt deze tijd zelf ingevuld.") }
        let base = t("Travel time from Apple Maps on \(checked.shortDay), with the wait and the walk.", "Reistijd van Apple Kaarten op \(checked.shortDay), met wachten en lopen.")
        let later = start.timeIntervalSince(checked) > TransitTimes.daysAhead * 86_400
        return base + " " + (later ? t("Race day isn't in the timetable yet, so we used the same weekday in an earlier week. We'll check again closer to the day.", "De wedstrijddag staat nog niet in de dienstregeling. Daarom gebruiken we dezelfde weekdag in een eerdere week. Dichter bij de dag controleren we opnieuw.")
            : t("Lines can run differently on race day, so check the departures before you leave.", "Op de wedstrijddag kan het vervoer anders rijden. Controleer daarom de vertrektijden voordat je weggaat."))
    }

    static func openMaps(from: Coordinate?, to: Coordinate) {
        let a = from.map { MKMapItem(placemark: .init(coordinate: $0.cl)) } ?? .forCurrentLocation(), b = MKMapItem(placemark: .init(coordinate: to.cl))
        b.name = t("Your spot", "Jouw plek")
        MKMapItem.openMaps(with: [a, b], launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeTransit])
    }

    var body: some View {
        Section {
            Button(t("See departures in Apple Maps", "Bekijk vertrektijden in Apple Kaarten"), systemImage: "tram") { Self.openMaps(from: from, to: to) }
        } footer: {
            Text(Self.about(own, start: start))
        }
    }
}

struct StepList: View {
    let route: Route
    let unit: DistanceUnit

    var body: some View {
        Section("\(Words.distance(route.length, unit: unit)), \(Words.minutes(route.seconds)) min") {
            ForEach(Array(route.steps.enumerated()), id: \.offset) { i, s in
                HStack(spacing: 12) {
                    Image(systemName: s.symbol).frame(width: 28).foregroundStyle(Color.accentColor)
                    Text(s.sentence)
                    Spacer()
                    if i + 1 < route.steps.count {
                        Text(Words.distance(route.steps[i + 1].at - s.at, unit: unit)).monospacedDigit().font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
