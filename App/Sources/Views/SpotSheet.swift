import CheerPlanKit
import MapKit
import SwiftUI

/// Change one spot. The result is visible immediately.
struct SpotSheet: View {
    @Environment(RaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingKey.unit) private var unit = DistanceUnit.local
    let raceID: UUID
    let spotID: UUID

    @State private var metres = 0.0
    @State private var leg: LegCheck?
    @State private var repairs: [Repair] = []
    @State private var stay: PlanChange?
    @State private var camera = MapCameraPosition.automatic
    @State private var scale = 30.0

    var body: some View {
        NavigationStack {
            if let race = store.race(raceID), let i = race.spots.firstIndex(where: { $0.id == spotID }) { form(race, i) } else { Color.clear.onAppear { dismiss() } }
        }
    }

    private func form(_ race: Race, _ i: Int) -> some View {
        let low = (i > 0 ? race.spots[i - 1].metres : 0) + 500, high = i + 1 < race.spots.count ? race.spots[i + 1].metres - 500 : race.course.length
        return Form {
            Section {
                Map(position: $camera) {
                    CourseLayer(course: race.course, unit: unit, free: [race.course.coordinate(at: metres)], scale: scale)
                    ClosureLayer(closures: race.closures)
                    if let r = leg?.route { RouteLayer(route: r) }
                    Annotation("", coordinate: race.course.coordinate(at: metres).cl) { SpotNumber(number: i + 1, size: 32) }
                }
                .onMapCameraChange { scale = $0.scale(height: 260) }
                .frame(height: 260).listRowInsets(EdgeInsets())
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent(t("\(race.runnerNames) \(race.runners.count == 1 ? "passes" : "pass") at", "\(race.runnerNames) \(race.runners.count == 1 ? "komt" : "komen") langs om"), value: race.firstArrival(at: metres).clock).font(.headline).monospacedDigit()
                    if high > low {
                        Slider(value: $metres, in: low...high) { Text(t("Place on the course", "Plaats op het parcours")) } onEditingChanged: { editing in
                            if !editing { change(race, i) { $0.metres = snap(metres, race, high) } }
                        }
                        Text(t("Slide to move the spot along the course", "Schuif om de plek langs het parcours te verplaatsen")).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            Section(t("Travel to this spot by", "Reis naar deze plek met")) {
                Picker(t("Travel", "Reis"), selection: .init(get: { race.spots[i].mode }, set: { m in change(race, i) { $0.mode = m } })) {
                    ForEach(TravelMode.allCases) { Label($0.label, systemImage: $0.icon).tag($0) }
                }
                if let leg, leg.route != nil {
                    LabeledContent("\(Words.minutes(leg.travelSeconds)) min", value: leg.words)
                        .foregroundStyle(leg.status == .impossible ? Color.red : Color.primary)
                } else if leg != nil { Text(race.home == nil && i == 0 ? t("Add your start place to see the travel time", "Voeg je vertrekpunt toe om de reistijd te zien") : t("All routes are closed", "Alle routes zijn dicht")) }
            }
            if race.spots[i].mode == .transit, let from = i > 0 ? race.course.coordinate(at: race.spots[i - 1].metres) : race.home?.coordinate {
                let to = race.course.coordinate(at: race.spots[i].metres), minutes = Words.minutes(leg?.travelSeconds ?? 0)
                Section {
                    Stepper(t("The trip takes \(minutes) min", "De reis duurt \(minutes) min"), value: .init(get: { minutes }, set: { m in
                        change(race, i) { $0.own = .init(from: from, to: to, seconds: Double(m) * 60) }
                    }), in: 1...300)
                    if let own = race.spots[i].own, own.checked == nil, own.fits(from, to) {
                        Button(t("Use the time from Apple Maps", "Gebruik de tijd van Apple Kaarten")) { change(race, i) { $0.own = nil } }
                    }
                    Button(t("See departures in Apple Maps", "Bekijk vertrektijden in Apple Kaarten"), systemImage: "tram") { TransitHelp.openMaps(from: from, to: to) }
                } footer: {
                    if let route = leg?.route { Text(TransitHelp.about(route.isEstimate ? nil : race.spots[i].own, start: race.start)) }
                }
            }
            if let stay {
                Section {
                    Button(t("Stay here until \(stay.trip.firstRunner.clock)", "Blijf hier tot \(stay.trip.firstRunner.clock)")) { use(stay, race) }
                } header: { Text(t("\(race.runnerNames) \(race.runners.count == 1 ? "passes" : "pass") here again", "\(race.runnerNames) \(race.runners.count == 1 ? "komt" : "komen") hier nog een keer langs")) } footer: {
                    let lost = race.spots.filter { s in !stay.spots.contains { $0.id == s.id } }.map { Words.mark($0.metres, of: race.course, unit: unit) }
                    if !lost.isEmpty { Text(t("You then do not go to: \(lost.joined(separator: ", ")).", "Je gaat dan niet naar: \(lost.joined(separator: ", ")).")) }
                }
            }
            if !repairs.isEmpty {
                Section(t("Changes that work", "Oplossingen die werken")) {
                    ForEach(repairs) { r in
                        Button { use(r, race) } label: {
                            LabeledContent {
                                Text(r.leg?.words ?? t("\(r.spots.count) spots left", "\(r.spots.count) plekken over")).font(.subheadline)
                            } label: { Text(title(r, race)).foregroundStyle(Color.accentColor) }
                        }
                    }
                }
            }
            Section { Button(t("Remove this spot", "Verwijder deze plek"), role: .destructive) { remove(race, i) } }
        }
        .navigationTitle(t("Spot \(i + 1), \(Words.mark(metres, of: race.course, unit: unit).lowercased())", "Plek \(i + 1), \(Words.mark(metres, of: race.course, unit: unit).lowercased())")).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(t("Done", "Klaar")) { dismiss() } } }
        .task(id: race) {
            metres = race.spots[i].metres
            let all = await PlanEngine.shared.check(race)
            guard all.indices.contains(i) else { return }
            leg = all[i]
            let here = race.course.coordinate(at: metres)
            camera = .region(MapFrame.region(leg?.route?.line ?? [here], room: 1.5))
            stay = await PlanEngine.shared.staying(at: i, in: race)
            await store.updateTransit(raceID)
            repairs = all[i].status == .comfortable ? [] : await PlanEngine.shared.repairs(race, index: i)
        }
    }

    private func snap(_ m: Double, _ race: Race, _ high: Double) -> Double {
        if race.course.length - m < 300, high >= race.course.length { return race.course.length }
        return min(high, (m / unit.metres * 2).rounded() / 2 * unit.metres)
    }

    private func title(_ r: Repair, _ race: Race) -> String {
        switch r.kind {
        case .mode(let m): t("\(m.label) to this spot", "\(m.label) naar deze plek")
        case .move(let m): t("Move the spot to \(Words.mark(m, of: race.course, unit: unit))", "Verplaats de plek naar \(Words.mark(m, of: race.course, unit: unit))")
        case .skip: t("Remove this spot", "Verwijder deze plek")
        }
    }

    private func change(_ race: Race, _ i: Int, _ edit: (inout Spot) -> Void) {
        var r = race
        edit(&r.spots[i])
        store.save(r)
    }

    private func use(_ repair: Repair, _ race: Race) {
        var r = race
        r.spots = repair.spots
        if repair.kind == .skip { dismiss() }
        store.save(r)
    }

    private func use(_ change: PlanChange, _ race: Race) {
        var r = race
        r.spots = change.spots
        dismiss()
        store.offerUndo(t("Plan changed", "Plan gewijzigd"), race)
        store.save(r)
    }

    private func remove(_ race: Race, _ i: Int) {
        var r = race
        r.spots.remove(at: i)
        dismiss()
        store.save(r)
    }
}
