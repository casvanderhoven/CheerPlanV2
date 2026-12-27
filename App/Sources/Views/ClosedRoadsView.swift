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
    @State private var showAll = false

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
                ForEach(race.closures.filter { $0.official == nil }) { c in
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
                    let own = r.closures.filter { $0.official == nil }, ids = rows.map { own[$0].id }
                    r.closures.removeAll { ids.contains($0.id) }
                    store.save(r)
                }
            } header: { Text("Roads that you closed") } footer: {
                if race.closures.contains(where: { $0.official == nil }) { Text("Swipe left to open a road again.") }
            }
            official(race)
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

    /// The closures of the road authorities, with the closest one to the course first.
    @ViewBuilder private func official(_ race: Race) -> some View {
        if OfficialClosures.covers(race.course) {
            let all = race.closures.filter { $0.official != nil }.map { c in (c, race.course.nearest(to: c.lines[0][c.lines[0].count / 2]).offset) }.sorted { $0.1 < $1.1 }.map(\.0)
            Section {
                ForEach(showAll ? all : Array(all.prefix(6))) { c in
                    Toggle(isOn: closed(c, race)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.name.isEmpty ? "Road without a name" : c.name)
                            if let o = c.official {
                                Text("\(reason(o.reason)), \(o.authority)").font(.subheadline).foregroundStyle(.secondary)
                                Text("\(period(o)). \(who(c))").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if all.count > 6 { Button(showAll ? "Show less" : "Show all \(all.count)") { showAll.toggle() } }
                if store.checking.contains(raceID) {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Checking the official closures")
                    }
                } else { Button("Check again", systemImage: "arrow.clockwise") { Task { await store.checkClosures(raceID) } } }
            } header: { Text("Official closures on race day") } footer: { Text(status(race, count: all.count)) }
        } else {
            Section { Text("Official closures are available only for races in the Netherlands. Here, tap each closed road yourself.").font(.subheadline) } header: { Text("Official closures") }
        }
    }

    private func status(_ race: Race, count: Int) -> String {
        if store.checkFailed.contains(raceID) { return "The official closures did not arrive. Check your connection and try again." }
        guard let date = race.closuresChecked else { return "" }
        let found = count == 0 ? "No official closures found around the course and your start place." : "Switch a road off if you know that it is open. You can usually walk along a closed road."
        return "\(found) Checked on \(date.shortDay), \(date.clock). Towns add closures until the last days, so CheerPlan checks again. Source: NDW, open data of the Dutch road authorities."
    }

    private func reason(_ r: Closure.Reason) -> String {
        switch r {
        case .roadworks: "Roadworks"
        case .event: "Event"
        case .accident: "Accident"
        case .other: "Closure"
        }
    }

    private func period(_ o: Closure.Official) -> String {
        guard let end = o.until else { return "From \(o.from.shortDay), no end date" }
        if Calendar.current.isDate(o.from, inSameDayAs: end) { return "\(o.from.shortDay), \(o.from.clock) to \(end.clock)" }
        return "\(o.from.shortDay), \(o.from.clock) to \(end.shortDay), \(end.clock)"
    }

    private func who(_ c: Closure) -> String {
        let one = c.official?.bothWays == false ? " in one direction" : ""
        switch (c.modes?.contains(.drive) ?? true, c.modes?.contains(.cycle) ?? true) {
        case (true, false): return "Closed for cars\(one)"
        case (false, true): return "Closed for bicycles\(one)"
        default: return "Closed for cars and bicycles\(one)"
        }
    }

    private func closed(_ c: Closure, _ race: Race) -> Binding<Bool> {
        .init(get: { !c.isOpen }, set: { v in
            var r = race
            if let i = r.closures.firstIndex(where: { $0.id == c.id }) { r.closures[i].official?.reopened = v ? nil : true }
            store.save(r)
        })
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
