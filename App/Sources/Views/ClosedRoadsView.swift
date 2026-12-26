import CheerPlanKit
import MapKit
import SwiftUI

/// The routes never use these roads.
struct ClosedRoadsView: View {
    @Environment(RaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let raceID: UUID

    @State private var camera = MapCameraPosition.automatic
    @State private var hint: String?
    @State private var choose = false

    var body: some View {
        NavigationStack {
            if let race = store.race(raceID) { form(race) }
        }
    }

    private func form(_ race: Race) -> some View {
        List {
            Section {
                MapReader { reader in
                    Map(position: $camera) {
                        CourseLayer(course: race.course, unit: .kilometres)
                        ClosureLayer(closures: race.closures)
                    }
                    .onTapGesture { p in
                        if let c = reader.convert(p, from: .local) { Task { await close(Coordinate(c), race) } }
                    }
                }
                .frame(height: 380).listRowInsets(EdgeInsets())
            } header: { Text("Tap a road to close it") } footer: { Text(hint ?? "Zoom in to see the streets. Your routes then go around the closed road.") }
            Section {
                Button("Find a street by name", systemImage: "magnifyingglass") { choose = true }
                ForEach(race.closures) { c in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(c.name)
                        Picker("Closed for", selection: scope(c, race)) {
                            Text("Closed for all").tag(Closure.Scope.everyone)
                            Text("Only for cars").tag(Closure.Scope.cars)
                        }
                        .pickerStyle(.segmented)
                    }
                }
                .onDelete { rows in
                    var r = race
                    r.closures.remove(atOffsets: rows)
                    store.save(r)
                }
            } header: { Text("Roads that you closed") } footer: { if !race.closures.isEmpty { Text("Swipe left to open a road again.") } }
            Section {
                Toggle("Closed for cars", isOn: rule(\.closedForCars, race))
                Toggle("You can cross it on foot or by bicycle", isOn: rule(\.canCross, race))
            } header: { Text("The race course") } footer: {
                Text("Cars then stay away from the course. You get a parking place and a short walk. A crossing adds one minute to a trip.")
            }
        }
        .navigationTitle("Closed roads").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .sheet(isPresented: $choose) { StreetSearch(race: race) { name in Task { await close(name, race) } } }
        .onAppear { camera = .region(MapFrame.region(race.course.points)) }
    }

    private func rule(_ key: WritableKeyPath<CourseRules, Bool>, _ race: Race) -> Binding<Bool> {
        .init(get: { race.rules[keyPath: key] }, set: { v in
            var r = race
            r.rules[keyPath: key] = v
            store.save(r)
        })
    }

    private func scope(_ c: Closure, _ race: Race) -> Binding<Closure.Scope> {
        .init(get: { c.scope }, set: { v in
            var r = race
            if let i = r.closures.firstIndex(where: { $0.id == c.id }) { r.closures[i].scope = v }
            store.save(r)
        })
    }

    private func close(_ c: Coordinate, _ race: Race) async {
        guard let road = await PlanEngine.shared.road(race, near: c) else {
            hint = "No road found here. Zoom in and tap on the road"
            return
        }
        guard var r = store.race(raceID) else { return }
        if let i = r.closures.firstIndex(where: { $0.lines.contains(road.line) || $0.lines.contains(road.line.reversed()) }) {
            hint = "\(r.closures[i].name) is open again"
            r.closures.remove(at: i)
        } else {
            let name = road.name.isEmpty ? "Road without a name" : road.name
            r.closures.append(Closure(name: name, lines: [road.line]))
            hint = "\(name) is closed between two junctions"
        }
        store.save(r)
    }

    private func close(_ name: String, _ race: Race) async {
        let lines = await PlanEngine.shared.lines(race, named: name)
        guard !lines.isEmpty, var r = store.race(raceID) else { return }
        r.closures.append(Closure(name: name, lines: lines))
        store.save(r)
        hint = "\(name) is closed over its full length"
        camera = .region(MapFrame.region(lines.flatMap { $0 }, room: 2))
    }
}

private struct StreetSearch: View {
    @Environment(\.dismiss) private var dismiss
    let race: Race
    let pick: (String) -> Void
    @State private var names: [String] = []
    @State private var text = ""

    private var found: [String] { text.isEmpty ? names : names.filter { $0.localizedStandardContains(text) } }

    var body: some View {
        NavigationStack {
            List(found.prefix(200), id: \.self) { n in
                Button(n) {
                    pick(n)
                    dismiss()
                }
                .foregroundStyle(Color.primary)
            }
            .overlay { if found.isEmpty { ContentUnavailableView("No street found", systemImage: "road.lanes") } }
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Street name")
            .navigationTitle("Close a street").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { names = await PlanEngine.shared.streetNames(race) }
        }
    }
}
