import CheerPlanKit
import MapKit
import SwiftUI

/// The full map. A tap on the course shows what a new spot does to the plan, before the plan changes.
struct RaceMapView: View {
    @Environment(RaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingKey.unit) private var unit = DistanceUnit.kilometres
    let raceID: UUID

    @State private var legs: [LegCheck] = []
    @State private var camera = MapCameraPosition.automatic
    @State private var passes: [Course.Pass] = []
    @State private var hint: String?
    @State private var satellite = false
    @State private var scale = 30.0
    @State private var change: PlanChange?
    /// The trip that is visible on its own. Nil: all trips.
    @State private var trip: Int?
    /// The spot under the finger, and its place on the course.
    @State private var drag: (index: Int, metres: Double)?

    var body: some View {
        NavigationStack {
            if let race = store.race(raceID) { map(race) }
        }
    }

    /// The race with the spots as they are on the screen now.
    private func shown(_ race: Race) -> Race {
        var r = race
        if let drag, r.spots.indices.contains(drag.index) { r.spots[drag.index].metres = drag.metres }
        else if let change, change.kind == .move { r.spots = change.spots }
        return r
    }

    private func map(_ race: Race) -> some View {
        let now = shown(race)
        return MapReader { reader in
            Map(position: $camera) {
                CourseLayer(course: race.course, unit: unit, free: now.spots.map { race.course.coordinate(at: $0.metres) }, scale: scale)
                ClosureLayer(closures: race.closures)
                routes
                if let home = race.home { Marker(home.name, systemImage: "house", coordinate: home.coordinate.cl).tint(.primary) }
                SpotLayer(race: now, size: 32, times: true, scale: scale) { i, point, ended in
                    guard let c = reader.convert(point, from: .global) else { return }
                    move(i, to: Coordinate(c), ended: ended, race)
                }
                if let change, change.kind == .add {
                    Annotation("", coordinate: race.course.coordinate(at: change.spot.metres).cl) {
                        Image(systemName: "plus").font(.headline).frame(width: 36, height: 36).background(Color(.systemBackground), in: .circle)
                            .overlay(Circle().strokeBorder(Color.primary, lineWidth: 3)).accessibilityLabel(t("New spot", "Nieuwe plek"))
                    }
                }
                UserAnnotation()
            }
            .mapStyle(satellite ? .hybrid : .standard(pointsOfInterest: .including([.publicTransport, .parking, .restroom, .cafe])))
            .mapControls {
                MapCompass()
                MapScaleView()
            }
            .onMapCameraChange { scale = $0.scale(height: 620) }
            .onTapGesture { p in
                guard let c = reader.convert(p, from: .local), let e = reader.convert(CGPoint(x: p.x + 24, y: p.y), from: .local) else { return }
                tap(Coordinate(c), reach: max(30, Coordinate(c).distance(to: Coordinate(e))), race)
            }
        }
        .safeAreaInset(edge: .bottom) {
            Group {
                if let change { preview(change, race) } else { overview(race) }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(.bar)
        }
        .confirmationDialog(t("\(race.runnerNames) \(race.runners.count == 1 ? "passes" : "pass") here more than one time", "\(race.runnerNames) \(race.runners.count == 1 ? "komt" : "komen") hier meer dan één keer langs"),
                            isPresented: .init(get: { !passes.isEmpty }, set: { if !$0 { passes = [] } }), titleVisibility: .visible) {
            ForEach(passes, id: \.metres) { p in
                Button("\(race.firstArrival(at: p.metres).clock), \(Words.mark(p.metres, of: race.course, unit: unit))") { look(p.metres, race) }
            }
        }
        .navigationTitle(t("Map", "Kaart")).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(satellite ? t("Street map", "Straatkaart") : t("Satellite", "Satelliet"), systemImage: satellite ? "map" : "globe.europe.africa") { satellite.toggle() }
            }
            ToolbarItem(placement: .confirmationAction) { Button(t("Done", "Klaar")) { dismiss() } }
        }
        .task(id: race) {
            if legs.isEmpty { showAll(race) }
            legs = await PlanEngine.shared.check(race)
            if let trip, !legs.indices.contains(trip) { self.trip = nil }
        }
    }

    @MapContentBuilder private var routes: some MapContent {
        let all = change?.legs ?? legs
        ForEach(Array(all.enumerated()), id: \.offset) { i, leg in
            if let route = leg.route { RouteLayer(route: route, faded: isFaded(i)) }
        }
    }

    private func isFaded(_ i: Int) -> Bool {
        if let change { return i != change.index && i != change.index + 1 }
        return trip.map { $0 != i } ?? false
    }

    // MARK: Bottom of the screen

    private func overview(_ race: Race) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if legs.contains(where: { $0.route != nil }) { pager(race) }
            HStack(spacing: 20) {
                legend(t("Course of \(race.runnerNames)", "Parcours van \(race.runnerNames)"), Color.runner)
                legend(t("Your way", "Jouw route"), Color.way)
            }
            Text(hint ?? (race.spots.isEmpty ? t("Tap the course to add a spot", "Tik op het parcours voor een nieuwe plek")
                          : t("Tap the course to add a spot. Drag a number to move it", "Tik op het parcours voor een nieuwe plek. Sleep een nummer om het te verplaatsen")))
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    /// One trip at a time, because the trips lie on top of each other.
    private func pager(_ race: Race) -> some View {
        HStack(spacing: 8) {
            Button(t("Previous trip", "Vorige route"), systemImage: "chevron.left") { step(-1, race) }.labelStyle(.iconOnly).frame(width: 44, height: 44)
            VStack(spacing: 2) {
                if let trip, legs.indices.contains(trip) {
                    let leg = legs[trip]
                    Text(t("Trip \(trip + 1) of \(legs.count), to \(Words.mark(leg.spot.metres, of: race.course, unit: unit))", "Route \(trip + 1) van \(legs.count), naar \(Words.mark(leg.spot.metres, of: race.course, unit: unit))")).font(.headline)
                    Text(leg.route == nil ? t("No open route", "Geen open route") : "\(leg.spot.mode.label) \(Words.minutes(leg.travelSeconds)) min" + (leg.free == nil ? "" : ", \(leg.words)"))
                        .font(.subheadline).foregroundStyle(leg.status == .impossible ? Color.red : Color.secondary)
                } else { Text(t("All trips", "Alle routes")).font(.headline) }
            }
            .frame(maxWidth: .infinity).accessibilityElement(children: .combine)
            Button(t("Next trip", "Volgende route"), systemImage: "chevron.right") { step(1, race) }.labelStyle(.iconOnly).frame(width: 44, height: 44)
        }
        .font(.headline)
    }

    /// The order is: all trips, trip 1, trip 2 and so on, and then all trips again.
    private func step(_ by: Int, _ race: Race) {
        let count = legs.count + 1, now = trip.map { $0 + 1 } ?? 0, next = (now + by + count) % count
        trip = next == 0 ? nil : next - 1
        withAnimation {
            if let trip, let line = legs[trip].route?.line { camera = .region(MapFrame.region(line, room: 1.6)) } else { showAll(race) }
        }
    }

    private func showAll(_ race: Race) { camera = .region(MapFrame.region(race.course.points + (race.home.map { [$0.coordinate] } ?? []))) }

    private func legend(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 8) {
            Capsule().fill(color).frame(width: 20, height: 5)
            Text(text).font(.subheadline)
        }
    }

    private func preview(_ c: PlanChange, _ race: Race) -> some View {
        let place = Words.mark(c.spot.metres, of: race.course, unit: unit), add = c.kind == .add
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(add ? place : t("Spot \(c.index + 1) to \(place)", "Plek \(c.index + 1) naar \(place)")).font(.title2.weight(.semibold))
                Text(t("\(race.runnerNames) \(race.runners.count == 1 ? "passes" : "pass") at \(race.firstArrival(at: c.spot.metres).clock)", "\(race.runnerNames) \(race.runners.count == 1 ? "komt" : "komen") langs om \(race.firstArrival(at: c.spot.metres).clock)"))
            }
            if c.trip.free != nil || race.home != nil {
                Divider()
                effect(t("\(c.spot.mode.label) to this spot", "\(c.spot.mode.label) naar deze plek"), c.trip)
            }
            if let next = c.next {
                Divider()
                effect(t("Then to \(Words.place(next.spot.metres, of: race.course, unit: unit))", "Daarna naar \(Words.place(next.spot.metres, of: race.course, unit: unit))"), next)
            }
            let yes = add ? t("Add this spot", "Voeg deze plek toe") : t("Move the spot", "Verplaats de plek")
            let no = add ? t("Do not add", "Niet toevoegen") : t("Do not move", "Niet verplaatsen")
            // The main button is the choice that keeps the plan possible.
            MainButton(title: c.works ? yes : no) { c.works ? use(c, race) : cancel(race) }
            Button(c.works ? no : add ? t("Add anyway", "Toch toevoegen") : t("Move anyway", "Toch verplaatsen")) { c.works ? cancel(race) : use(c, race) }
                .frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    private func effect(_ title: String, _ leg: LegCheck) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(leg.free == nil && leg.leaveIsKnown ? "\(Words.minutes(leg.travelSeconds)) min" : leg.words).fontWeight(.semibold).monospacedDigit()
        }
        .foregroundStyle(leg.status == .impossible ? Color.red : Color.primary)
        .accessibilityElement(children: .combine)
    }

    // MARK: Changes

    private func tap(_ c: Coordinate, reach: Double, _ race: Race) {
        let found = race.course.passes(near: c, within: reach)
        if found.isEmpty { hint = t("Tap closer to the orange course", "Tik dichter bij het oranje parcours") } else if found.count == 1 { look(found[0].metres, race) } else { passes = Array(found.prefix(5)) }
    }

    private func look(_ metres: Double, _ race: Race) {
        passes = []
        guard !race.spots.contains(where: { abs($0.metres - metres) < 300 }) else {
            change = nil
            return hint = t("You already have a spot here", "Je hebt hier al een plek")
        }
        Task {
            let new = await PlanEngine.shared.adding(metres, to: race)
            show(new, race)
        }
    }

    private func move(_ i: Int, to c: Coordinate, ended: Bool, _ race: Race) {
        guard race.spots.indices.contains(i) else { return }
        let metres = race.course.nearest(to: c, in: PlanChange.room(for: i, in: race)).metres
        drag = (i, metres)
        guard ended else { return }
        Task {
            let new = await PlanEngine.shared.moving(i, to: metres, in: race)
            drag = nil
            if let new { show(new, race) }
        }
    }

    private func show(_ new: PlanChange, _ race: Race) {
        change = new
        trip = nil
        hint = nil
        let lines = [new.trip.route?.line, new.next?.route?.line].compactMap { $0 }.flatMap { $0 }
        withAnimation { camera = .region(MapFrame.region(lines + [race.course.coordinate(at: new.spot.metres)], room: 1.5)) }
    }

    private func cancel(_ race: Race) {
        change = nil
        withAnimation { showAll(race) }
    }

    private func use(_ c: PlanChange, _ race: Race) {
        var r = race
        r.spots = c.spots
        change = nil
        hint = c.kind == .add ? t("Spot \(c.index + 1) added", "Plek \(c.index + 1) toegevoegd") : t("Spot \(c.index + 1) moved", "Plek \(c.index + 1) verplaatst")
        store.save(r)
    }
}
