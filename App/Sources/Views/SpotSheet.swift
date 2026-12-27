import CheerPlanKit
import MapKit
import SwiftUI

/// Change one spot. The result is visible immediately.
struct SpotSheet: View {
    @Environment(RaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingKey.unit) private var unit = DistanceUnit.kilometres
    let raceID: UUID
    let spotID: UUID

    @State private var metres = 0.0
    @State private var leg: LegCheck?
    @State private var repairs: [Repair] = []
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
                    LabeledContent("\(race.runnerNames) \(race.runners.count == 1 ? "passes" : "pass") at", value: race.firstArrival(at: metres).clock).font(.headline).monospacedDigit()
                    if high > low {
                        Slider(value: $metres, in: low...high) { Text("Place on the course") } onEditingChanged: { editing in
                            if !editing { change(race, i) { $0.metres = snap(metres, race, high) } }
                        }
                        Text("Slide to move the spot along the course").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Travel to this spot by") {
                Picker("Travel", selection: .init(get: { race.spots[i].mode }, set: { m in change(race, i) { $0.mode = m } })) {
                    ForEach(TravelMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                if let leg, leg.route != nil {
                    LabeledContent("\(Words.minutes(leg.travelSeconds)) min", value: leg.words)
                        .foregroundStyle(leg.status == .impossible ? Color.red : Color.primary)
                } else if leg != nil { Text(race.home == nil && i == 0 ? "Add your start place to see the travel time" : "All routes are closed") }
            }
            if !repairs.isEmpty {
                Section("Changes that work") {
                    ForEach(repairs) { r in
                        Button { use(r, race) } label: {
                            LabeledContent {
                                Text(r.leg?.words ?? "\(r.spots.count) spots left").font(.subheadline)
                            } label: { Text(title(r, race)).foregroundStyle(Color.accentColor) }
                        }
                    }
                }
            }
            Section { Button("Remove this spot", role: .destructive) { remove(race, i) } }
        }
        .navigationTitle("Spot \(i + 1), \(Words.mark(metres, of: race.course, unit: unit).lowercased())").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .task(id: race) {
            metres = race.spots[i].metres
            let all = await PlanEngine.shared.check(race)
            guard all.indices.contains(i) else { return }
            leg = all[i]
            let here = race.course.coordinate(at: metres)
            camera = .region(MapFrame.region(leg?.route?.line ?? [here], room: 1.5))
            repairs = all[i].status == .comfortable ? [] : await PlanEngine.shared.repairs(race, index: i)
        }
    }

    private func snap(_ m: Double, _ race: Race, _ high: Double) -> Double {
        if race.course.length - m < 300, high >= race.course.length { return race.course.length }
        return min(high, (m / unit.metres * 2).rounded() / 2 * unit.metres)
    }

    private func title(_ r: Repair, _ race: Race) -> String {
        switch r.kind {
        case .mode(let m): "\(m.label) to this spot"
        case .move(let m): "Move the spot to \(Words.mark(m, of: race.course, unit: unit))"
        case .skip: "Remove this spot"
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

    private func remove(_ race: Race, _ i: Int) {
        var r = race
        r.spots.remove(at: i)
        dismiss()
        store.save(r)
    }
}
