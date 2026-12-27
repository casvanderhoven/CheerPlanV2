import CheerPlanKit
import MapKit
import SwiftUI

/// The plan of one race: a real map, and the day as a list in the order in which it happens.
struct PlanView: View {
    @Environment(RaceStore.self) private var store
    @AppStorage(SettingKey.unit) private var unit = DistanceUnit.kilometres
    let id: UUID

    @State private var legs: [LegCheck] = []
    @State private var streets: [UUID: String] = [:]
    @State private var streetState = PlanEngine.Streets.ready
    @State private var camera = MapCameraPosition.automatic
    @State private var sheet: Sheet?
    @State private var day: Day?
    @State private var directions: LegCheck?
    @State private var scale = 50.0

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
        if let race = store.race(id) { content(race) } else { ContentUnavailableView("This race is not available", systemImage: "figure.run") }
    }

    private func content(_ race: Race) -> some View {
        List {
            Section {
                Button { sheet = .map } label: { overview(race) }.buttonStyle(.plain).listRowInsets(EdgeInsets())
                    .accessibilityLabel("Open the map").accessibilityIdentifier("open-map")
            }
            if streetState != .ready { noStreets(race) }
            Section {
                if let home = race.home, let first = legs.first, first.leaveIsKnown {
                    row(time: first.leaveBy, icon: AnyView(Image(systemName: "house").frame(width: 28))) {
                        Text("Leave \(home.name)")
                    }
                }
                ForEach(Array(legs.enumerated()), id: \.element.id) { i, leg in
                    if leg.route != nil || i > 0 || race.home != nil { trip(leg, race) }
                    Button { sheet = .spot(leg.spot.id) } label: { spot(i, leg, race) }.accessibilityIdentifier("spot-\(i + 1)")
                }
                Button("Add a spot", systemImage: "plus") { sheet = .map }
            } header: { Text(headline(race)) }
            Section {
                Button("Closed roads", systemImage: "minus.circle") { sheet = .roads }
                    .badge(race.closures.filter { !$0.isOpen }.isEmpty ? nil : Text("\(race.closures.filter { !$0.isOpen }.count)"))
                Button("Runners, start time and start place", systemImage: "slider.horizontal.3") { sheet = .details }
                Button("Practice race day", systemImage: "play") { day = .practice }.disabled(race.spots.isEmpty)
            }
        }
        .navigationTitle(race.name).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Share", systemImage: "square.and.arrow.up") { sheet = .share } } }
        .safeAreaInset(edge: .bottom) {
            MainButton(title: race.session == nil ? "Start race day" : race.session?.phase == .finished ? "See the results" : "Continue race day") { day = .real }
                .disabled(race.spots.isEmpty).padding(16).background(.bar)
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
        .sheet(item: $directions) { leg in DirectionsView(race: race, leg: leg) }
        .fullScreenCover(item: $day) { d in RaceDayView(race: race, practice: d == .practice, store: store) }
    }

    private struct Version: Equatable {
        let race: Race, streets: Int
    }

    private func headline(_ race: Race) -> String {
        // The first calculation needs a moment. Do not say "0 times" before the answer is known.
        if legs.isEmpty { return race.spots.isEmpty ? "No spots yet" : "Your plan" }
        let n = legs.filter { $0.status != .impossible }.count
        return "You see \(race.runnerNames) \(n) \(n == 1 ? "time" : "times")"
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
            Label("Open map", systemImage: "arrow.up.left.and.arrow.down.right").font(.subheadline.weight(.medium))
                .padding(.horizontal, 12).frame(height: 36).background(.regularMaterial, in: .rect(cornerRadius: 10)).padding(12)
        }
        .contentShape(.rect)
    }

    private func row(time: Date, icon: AnyView, @ViewBuilder text: () -> some View) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(time.clock).monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
            icon
            text()
            Spacer(minLength: 0)
        }
    }

    private func spot(_ i: Int, _ leg: LegCheck, _ race: Race) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(leg.firstRunner.clock).monospacedDigit().font(.body.weight(.semibold)).frame(width: 52, alignment: .leading)
            SpotNumber(number: i + 1)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(race.runnerNames) at \(Words.place(leg.spot.metres, of: race.course, unit: unit))").font(.body.weight(.semibold))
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
                Text(leg.free == nil ? "" : leg.leaveBy.clock).monospacedDigit().foregroundStyle(Color.secondary).frame(width: 52, alignment: .leading)
                Image(systemName: leg.spot.mode.icon).foregroundStyle(Color.accentColor).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(leg.route == nil ? "No open route" : "\(leg.spot.mode.label) \(leg.route!.isEstimate ? "about " : "")\(Words.minutes(leg.travelSeconds)) min")
                        .foregroundStyle(Color.primary)
                    if leg.free != nil, leg.route != nil {
                        Text(leg.words).font(.subheadline)
                            .foregroundStyle(leg.status == .impossible ? Color.red : leg.status == .tight ? Color.orange : Color.secondary)
                    }
                }
                Spacer(minLength: 0)
                Text(leg.status == .impossible ? "Fix" : "Directions").font(.subheadline.weight(.medium)).foregroundStyle(leg.status == .impossible ? Color.red : Color.accentColor)
            }
            .contentShape(.rect)
        }
    }

    @ViewBuilder private func noStreets(_ race: Race) -> some View {
        if store.gettingStreets.contains(id) {
            Section {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Getting the streets")
                    Spacer()
                    Button("Stop") { store.stopStreets(id) }
                }
            } footer: { Text(streetState == .missing ? "Travel times are estimates until the streets arrive. You can already look at the plan." : "The route from your start place comes when the streets arrive.") }
        } else {
            Section {
                Button("Get the streets", systemImage: "arrow.down.circle") { store.getStreets(id) }
            } header: {
                if store.streetsFailed.contains(id) { Text("The streets did not arrive") }
            } footer: {
                Text(streetState == .missing ? "Without the streets, travel times are estimates and there are no directions."
                     : "The streets around your start place are not on this iPhone, so there is no route to the first spot.")
            }
        }
    }

    private func update(_ race: Race) async {
        streetState = await PlanEngine.shared.streetState(race)
        legs = await PlanEngine.shared.check(race)
        streets = await PlanEngine.shared.streets(race)
        // A race from a friend, or a race of which the download stopped with the app, gets its streets now.
        if streetState != .ready, !store.streetsFailed.contains(id), race.start > .now.addingTimeInterval(-86_400) { store.getStreets(id) }
    }
}

/// All instructions of one trip, with the route on the map.
struct DirectionsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingKey.unit) private var unit = DistanceUnit.kilometres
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
                        Annotation("Spot", coordinate: race.course.coordinate(at: leg.spot.metres).cl) {
                            SpotNumber(number: (race.spots.firstIndex { $0.id == leg.spot.id } ?? 0) + 1)
                        }
                    }
                    .frame(height: 320).listRowInsets(EdgeInsets())
                    if !route.crossings.isEmpty {
                        Label("This route crosses the race course \(route.crossings.count == 1 ? "one time" : "\(route.crossings.count) times"). Wait for a marshal or a gap between the runners.", systemImage: "figure.run")
                            .font(.subheadline)
                    }
                    StepList(route: route, unit: unit)
                }
            }
            .navigationTitle("\(leg.spot.mode.label) to \(Words.place(leg.spot.metres, of: race.course, unit: unit))").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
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
