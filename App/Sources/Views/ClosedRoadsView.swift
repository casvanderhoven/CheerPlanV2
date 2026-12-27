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
            } header: { Text(t("Tap a road to close it", "Tik op een weg om die af te sluiten")) } footer: { Text(hint ?? t("Zoom in to see the streets. Your routes then go around the closed road.", "Zoom in om de straten te zien. Je routes gaan dan om de afgesloten weg heen.")) }
            Section {
                Button(t("Find a street by name", "Zoek een straat op naam"), systemImage: "magnifyingglass") { choose = true }
                ForEach(race.closures.filter { $0.official == nil }) { c in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(c.name)
                        Picker(t("Closed for", "Dicht voor"), selection: scope(c, race)) {
                            Text(t("Closed for all", "Dicht voor iedereen")).tag(Closure.Scope.everyone)
                            Text(t("Only for cars", "Alleen voor auto's")).tag(Closure.Scope.cars)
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
            } header: { Text(t("Roads that you closed", "Wegen die jij hebt afgesloten")) } footer: {
                if race.closures.contains(where: { $0.official == nil }) { Text(t("Swipe left to open a road again.", "Veeg naar links om een weg weer te openen.")) }
            }
            official(race)
            Section {
                Toggle(t("Closed for cars", "Dicht voor auto's"), isOn: rule(\.closedForCars, race))
                Toggle(t("You can cross it on foot or by bicycle", "Je kunt lopend of fietsend oversteken"), isOn: rule(\.canCross, race))
            } header: { Text(t("The race course", "Het parcours")) } footer: {
                Text(t("Cars then stay away from the course. You get a parking place and a short walk. A crossing adds one minute to a trip.", "Auto's blijven dan weg van het parcours. Je krijgt een parkeerplek en een korte wandeling. Een oversteek kost één minuut extra."))
            }
        }
        .navigationTitle(t("Closed roads", "Afgesloten wegen")).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(t("Done", "Klaar")) { dismiss() } } }
        .sheet(isPresented: $choose) { StreetSearch(race: race) { name in Task { await close(name, race) } } }
        .onAppear { camera = .region(MapFrame.region(race.course.points)) }
    }

    /// The closures of the road authorities, with the closest one to the course first.
    @ViewBuilder private func official(_ race: Race) -> some View {
        if OfficialClosures.covers(race.course) {
            let all = groups(race)
            Section {
                ForEach(showAll ? all : Array(all.prefix(6)), id: \.[0].id) { group in
                    let c = group[0]
                    Toggle(isOn: closed(group, race)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.name.isEmpty ? t("Road without a name", "Weg zonder naam") : c.name)
                            if let o = c.official {
                                Text("\(reason(o.reason)), \(o.authority)").font(.subheadline).foregroundStyle(.secondary)
                                Text("\(period(o, race)). \(who(c))").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if all.count > 6 { Button(showAll ? t("Show less", "Toon minder") : t("Show all \(all.count)", "Toon alle \(all.count)")) { showAll.toggle() } }
                if store.checking.contains(raceID) {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(t("Checking the official closures", "Officiële afsluitingen controleren"))
                    }
                } else { Button(t("Check again", "Controleer opnieuw"), systemImage: "arrow.clockwise") { Task { await store.checkClosures(raceID) } } }
            } header: { Text(t("Official closures on race day", "Officiële afsluitingen op de wedstrijddag")) } footer: { Text(status(race, count: all.count)) }
        } else {
            Section { Text(t("Official closures are available only for races in the Netherlands. Here, tap each closed road yourself.", "Officiële afsluitingen zijn er alleen voor wedstrijden in Nederland. Tik hier zelf op elke afgesloten weg.")).font(.subheadline) } header: { Text(t("Official closures", "Officiële afsluitingen")) }
        }
    }

    /// The road authorities have one record for each part of a street. The list shows such parts as one street.
    private func groups(_ race: Race) -> [[Closure]] {
        let near = race.closures.filter { $0.official != nil }.map { c in (c, race.course.nearest(to: c.lines[0][c.lines[0].count / 2]).offset) }.sorted { $0.1 < $1.1 }.map(\.0)
        var out: [[Closure]] = [], place: [String: Int] = [:]
        for c in near {
            guard let o = c.official, !c.name.isEmpty else {
                out.append([c])
                continue
            }
            let key = "\(c.name)|\(o.authority)|\(o.reason)|\(period(o, race))|\(who(c))"
            if let i = place[key] { out[i].append(c) } else {
                place[key] = out.count
                out.append([c])
            }
        }
        return out
    }

    private func status(_ race: Race, count: Int) -> String {
        if store.checkFailed.contains(raceID) { return t("The official closures did not arrive. Check your connection and try again.", "De officiële afsluitingen zijn niet binnengekomen. Controleer je verbinding en probeer het opnieuw.") }
        guard let date = race.closuresChecked else { return "" }
        let found = count == 0 ? t("No official closures found around the course and your start place.", "Geen officiële afsluitingen gevonden rond het parcours en je vertrekpunt.") : t("Switch a road off if you know that it is open. You can usually walk along a closed road.", "Zet een weg uit als je weet dat die open is. Lopen langs een afgesloten weg kan meestal wel.")
        return t("\(found) Checked on \(date.shortDay), \(date.clock). Towns add closures until the last days, so CheerPlan checks again. Source: NDW, open data of the Dutch road authorities.", "\(found) Gecontroleerd op \(date.shortDay), \(date.clock). Gemeenten voegen tot de laatste dagen afsluitingen toe, dus CheerPlan controleert opnieuw. Bron: NDW, open data van de Nederlandse wegbeheerders.")
    }

    private func reason(_ r: Closure.Reason) -> String {
        switch r {
        case .roadworks: t("Roadworks", "Wegwerkzaamheden")
        case .event: t("Event", "Evenement")
        case .accident: t("Accident", "Ongeval")
        case .other: t("Closure", "Afsluiting")
        }
    }

    /// The race day is inside each period, so the start is interesting only when it is on that day.
    private func period(_ o: Closure.Official, _ race: Race) -> String {
        guard let end = o.until else { return t("No end date", "Geen einddatum") }
        let sameYear = Calendar.current.isDate(end, equalTo: race.start, toGranularity: .year)
        let last = sameYear ? end.shortDay : end.formatted(.dateTime.day().month(.abbreviated).year())
        if Calendar.current.isDate(o.from, inSameDayAs: end) { return t("\(last), \(o.from.clock) to \(end.clock)", "\(last), \(o.from.clock) tot \(end.clock)") }
        if o.from >= Calendar.current.startOfDay(for: race.start) { return t("\(o.from.shortDay), \(o.from.clock) to \(last), \(end.clock)", "\(o.from.shortDay), \(o.from.clock) tot \(last), \(end.clock)") }
        return t("Until \(last), \(end.clock)", "Tot \(last), \(end.clock)")
    }

    private func who(_ c: Closure) -> String {
        let one = c.official?.bothWays == false ? t(" in one direction", " in één richting") : ""
        switch (c.modes?.contains(.drive) ?? true, c.modes?.contains(.cycle) ?? true) {
        case (true, false): return t("Closed for cars\(one)", "Dicht voor auto's\(one)")
        case (false, true): return t("Closed for bicycles\(one)", "Dicht voor fietsers\(one)")
        default: return t("Closed for cars and bicycles\(one)", "Dicht voor auto's en fietsers\(one)")
        }
    }

    private func closed(_ group: [Closure], _ race: Race) -> Binding<Bool> {
        let ids = Set(group.map(\.id))
        return .init(get: { group.contains { !$0.isOpen } }, set: { v in
            var r = race
            for i in r.closures.indices where ids.contains(r.closures[i].id) { r.closures[i].official?.reopened = v ? nil : true }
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
            hint = t("No road found here. Zoom in and tap on the road", "Hier is geen weg gevonden. Zoom in en tik op de weg")
            return
        }
        guard var r = store.race(raceID) else { return }
        if let i = r.closures.firstIndex(where: { $0.lines.contains(road.line) || $0.lines.contains(road.line.reversed()) }) {
            hint = t("\(r.closures[i].name) is open again", "\(r.closures[i].name) is weer open")
            r.closures.remove(at: i)
        } else {
            let name = road.name.isEmpty ? t("Road without a name", "Weg zonder naam") : road.name
            r.closures.append(Closure(name: name, lines: [road.line]))
            hint = t("\(name) is closed between two junctions", "\(name) is dicht tussen twee kruispunten")
        }
        store.save(r)
    }

    private func close(_ name: String, _ race: Race) async {
        let lines = await PlanEngine.shared.lines(race, named: name)
        guard !lines.isEmpty, var r = store.race(raceID) else { return }
        r.closures.append(Closure(name: name, lines: lines))
        store.save(r)
        hint = t("\(name) is closed over its full length", "\(name) is dicht over de hele lengte")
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
            .overlay { if found.isEmpty { ContentUnavailableView(t("No street found", "Geen straat gevonden"), systemImage: "road.lanes") } }
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: t("Street name", "Straatnaam"))
            .navigationTitle(t("Close a street", "Sluit een straat af")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(t("Cancel", "Annuleer")) { dismiss() } } }
            .task { names = await PlanEngine.shared.streetNames(race) }
        }
    }
}
