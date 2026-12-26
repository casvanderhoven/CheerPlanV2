import CheerPlanKit
import MapKit
import SwiftUI

/// The full map. A tap on the course adds a spot.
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

    var body: some View {
        NavigationStack {
            if let race = store.race(raceID) { map(race) }
        }
    }

    private func map(_ race: Race) -> some View {
        MapReader { reader in
            Map(position: $camera) {
                CourseLayer(course: race.course, unit: unit)
                ClosureLayer(closures: race.closures)
                ForEach(legs.filter { $0.route != nil }) { RouteLayer(route: $0.route!) }
                if let home = race.home { Marker(home.name, systemImage: "house", coordinate: home.coordinate.cl).tint(.primary) }
                ForEach(Array(race.spots.enumerated()), id: \.element.id) { i, s in
                    Annotation(race.firstArrival(at: s.metres).clock, coordinate: race.course.coordinate(at: s.metres).cl) { SpotNumber(number: i + 1, size: 32) }
                }
                UserAnnotation()
            }
            .mapStyle(satellite ? .hybrid : .standard(pointsOfInterest: .including([.publicTransport, .parking, .restroom, .cafe])))
            .mapControls {
                MapCompass()
                MapScaleView()
            }
            .onTapGesture { p in
                guard let c = reader.convert(p, from: .local), let e = reader.convert(CGPoint(x: p.x + 24, y: p.y), from: .local) else { return }
                tap(Coordinate(c), reach: max(30, Coordinate(c).distance(to: Coordinate(e))), race)
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 20) {
                    legend("Course of \(race.runnerNames)", Color.runner)
                    legend("Your way", Color.accentColor)
                }
                Text(hint ?? "Tap the course to add a spot").font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(.bar)
        }
        .confirmationDialog("The runners pass here more than one time", isPresented: .init(get: { !passes.isEmpty }, set: { if !$0 { passes = [] } }), titleVisibility: .visible) {
            ForEach(passes, id: \.metres) { p in
                Button("\(race.firstArrival(at: p.metres).clock), at \(Words.mark(p.metres, of: race.course, unit: unit))") { add(p.metres, race) }
            }
        }
        .navigationTitle("Map").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { Button(satellite ? "Street map" : "Satellite", systemImage: "map") { satellite.toggle() } }
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
        .task(id: race) {
            if legs.isEmpty { camera = .region(MapFrame.region(race.course.points + (race.home.map { [$0.coordinate] } ?? []))) }
            legs = await PlanEngine.shared.check(race)
        }
    }

    private func legend(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 8) {
            Capsule().fill(color).frame(width: 20, height: 5)
            Text(text).font(.subheadline)
        }
    }

    private func tap(_ c: Coordinate, reach: Double, _ race: Race) {
        let found = race.course.passes(near: c, within: reach)
        if found.isEmpty { hint = "Tap closer to the orange course" } else if found.count == 1 { add(found[0].metres, race) } else { passes = Array(found.prefix(5)) }
    }

    private func add(_ metres: Double, _ race: Race) {
        passes = []
        guard !race.spots.contains(where: { abs($0.metres - metres) < 300 }) else { return hint = "You already have a spot here" }
        var r = race
        let next = r.spots.firstIndex { $0.metres > metres } ?? r.spots.count
        let mode = r.spots.indices.contains(next) ? r.spots[next].mode : r.spots.last?.mode ?? .walk
        r.spots.insert(Spot(metres: metres, mode: mode), at: next)
        store.save(r)
        hint = "Spot \(next + 1) added. \(race.runnerNames) passes at \(race.firstArrival(at: metres).clock)"
    }
}
