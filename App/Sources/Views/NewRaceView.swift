import CheerPlanKit
import MapKit
import SwiftUI
import UniformTypeIdentifiers

/// The questions that CheerPlan needs for a first plan.
struct NewRaceView: View {
    @Environment(RaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var file: URL?

    @State private var name = ""
    @State private var course: Course?
    @State private var loaded: URL?
    @State private var runner = ""
    @State private var finish = 4 * 3600.0
    @State private var start = Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: Date().addingTimeInterval(7 * 86_400)) ?? .now
    @State private var home: Place?
    @State private var mode = TravelMode.cycle
    @State private var pickFile = false
    @State private var askLink = false
    @State private var link = ""
    @State private var problem: String?
    @State private var working: String?

    private var missing: String? {
        if course == nil { return t("Add the course to continue", "Voeg het parcours toe om verder te gaan") }
        return runner.trimmingCharacters(in: .whitespaces).isEmpty ? t("Add the name of the runner to continue", "Vul de naam van de loper in om verder te gaan") : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let course {
                        HStack(spacing: 16) {
                            CourseShape(course: course).stroke(Color.runner, lineWidth: 3).frame(width: 44, height: 44)
                            VStack(alignment: .leading) {
                                TextField(t("Name of the race", "Naam van de wedstrijd"), text: $name).font(.headline)
                                Text(Words.number(course.length / 1000) + " km").foregroundStyle(.secondary)
                            }
                        }
                        Button(t("Use another course", "Gebruik een ander parcours")) { self.course = nil }
                    } else {
                        Button(t("Choose a GPX file", "Kies een GPX-bestand"), systemImage: "doc") { pickFile = true }
                        Button(t("Paste a link to a GPX file", "Plak een link naar een GPX-bestand"), systemImage: "link") { askLink = true }
                        NavigationLink { CourseDrawing { draw($0) } } label: { Label(t("Draw the course on the map", "Teken het parcours op de kaart"), systemImage: "scribble") }
                        NavigationLink { CourseHelp() } label: { Label(t("How do I find a GPX file?", "Hoe vind ik een GPX-bestand?"), systemImage: "questionmark.circle") }
                    }
                } header: { Text(t("Where is the race?", "Waar is de wedstrijd?")) } footer: {
                    if course == nil { Text(t("A GPX file holds the course. The race website often has one.", "Een GPX-bestand bevat het parcours. De website van de wedstrijd heeft er vaak een.")) }
                }
                Section(t("Who do you follow?", "Wie volg je?")) {
                    TextField(t("Name of the runner", "Naam van de loper"), text: $runner).textContentType(.givenName).accessibilityIdentifier("runner")
                    TimePicker(title: t("Expected finish time", "Verwachte eindtijd"), seconds: $finish, course: course)
                }
                Section(t("When does it start?", "Wanneer is de start?")) {
                    DatePicker("Start", selection: $start)
                }
                Section {
                    NavigationLink {
                        PlacePicker(place: $home, course: course)
                    } label: {
                        LabeledContent(t("You start from", "Je vertrekt vanaf"), value: home?.name ?? t("Choose a place", "Kies een plaats"))
                    }
                    Picker(t("You travel by", "Je reist met"), selection: $mode) {
                        ForEach(TravelMode.allCases) { Label($0.label, systemImage: $0.icon).tag($0) }
                    }
                } header: { Text(t("How do you travel?", "Hoe reis je?")) } footer: { Text(t("Your start place stays on this iPhone.", "Je vertrekpunt blijft op deze iPhone.")) }
            }
            .navigationTitle(t("New race", "Nieuwe wedstrijd")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(t("Cancel", "Annuleer")) { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if let missing { Text(missing).font(.subheadline).foregroundStyle(.secondary) }
                    MainButton(title: t("Make my plan", "Maak mijn plan")) { Task { await make() } }.disabled(missing != nil || working != nil)
                }
                .padding(16).background(.bar)
            }
            .overlay {
                if let working {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(working).font(.subheadline)
                    }
                    .padding(24).background(.regularMaterial, in: .rect(cornerRadius: 16))
                }
            }
            .fileImporter(isPresented: $pickFile, allowedContentTypes: [UTType("com.topografix.gpx") ?? .xml, .xml]) { result in
                if case .success(let url) = result { load(url) }
            }
            .alert(t("Link to a GPX file", "Link naar een GPX-bestand"), isPresented: $askLink) {
                TextField("https://", text: $link).textInputAutocapitalization(.never).keyboardType(.URL)
                Button(t("Cancel", "Annuleer"), role: .cancel) {}
                Button(t("Get the course", "Haal het parcours op")) { Task { await fetch() } }
            }
            .alert(t("The course did not open", "Het parcours ging niet open"), isPresented: .init(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK") {}
            } message: { Text(problem ?? "") }
            .task(id: file) {
                // This also runs after the place picker closes. Load each file one time.
                guard let file, file != loaded else { return }
                loaded = file
                load(file)
            }
        }
    }

    private func load(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do { try use(Data(contentsOf: url), fallback: url.deletingPathExtension().lastPathComponent) } catch { problem = t("This file has no course. Choose a GPX file with a track.", "Dit bestand heeft geen parcours. Kies een GPX-bestand met een track.") }
    }

    private func use(_ data: Data, fallback: String) throws {
        let g = try GPXFile(data: data)
        if name.isEmpty { name = g.name ?? fallback }
        draw(g.course)
    }

    private func draw(_ c: Course) {
        course = c
        if c.length < 15_000 { finish = max(600, (c.length * 0.36 / 300).rounded() * 300) } else if c.length < 30_000 { finish = 7200 }
    }

    private func fetch() async {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespaces)), url.scheme == "https" else {
            problem = t("The link must start with https", "De link moet beginnen met https")
            return
        }
        working = t("Getting the course", "Parcours ophalen")
        defer { working = nil }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            try use(data, fallback: url.deletingPathExtension().lastPathComponent)
        } catch { problem = t("This link does not give a GPX file. Download the file in Safari, then choose it here.", "Deze link geeft geen GPX-bestand. Download het bestand in Safari en kies het hier.") }
    }

    private func make() async {
        guard let course else { return }
        let race = Race(name: name.isEmpty ? t("Race", "Wedstrijd") : name, start: start, course: course,
                        runners: [Runner(name: runner.trimmingCharacters(in: .whitespaces), finishSeconds: finish)], home: home)
        working = t("Making your plan", "Je plan maken")
        await store.savePlan(race, mode: mode)
        store.open = race.id
        dismiss()
    }
}

struct TimePicker: View {
    let title: String
    @Binding var seconds: Double
    var course: Course?
    var minimum = 600.0

    private var hours: Binding<Int> { .init(get: { Int(seconds) / 3600 }, set: { seconds = Double($0 * 3600 + Int(seconds) % 3600) }) }
    private var minutes: Binding<Int> { .init(get: { Int(seconds) % 3600 / 60 }, set: { seconds = Double(Int(seconds) / 3600 * 3600 + $0 * 60) }) }

    private var pace: String {
        guard let course, course.length > 0 else { return "" }
        let p = Int(seconds / (course.length / 1000))
        return "\(p / 60):" + String(format: "%02d", p % 60) + t(" per km", " per km")
    }

    var body: some View {
        DisclosureGroup {
            HStack(spacing: 0) {
                Picker(t("Hours", "Uren"), selection: hours) { ForEach(0..<12, id: \.self) { Text(t("\($0) h", "\($0) uur")).tag($0) } }
                Picker(t("Minutes", "Minuten"), selection: minutes) { ForEach(0..<60, id: \.self) { Text("\($0) min").tag($0) } }
            }
            .pickerStyle(.wheel).frame(height: 128)
        } label: {
            LabeledContent {
                Text(Words.duration(seconds)).monospacedDigit()
            } label: {
                Text(title)
                if !pace.isEmpty { Text(pace) }
            }
        }
        .onChange(of: seconds) { _, v in if v < minimum { seconds = minimum } }
    }
}

/// Choose the place from which the supporter starts: here, a search result, or a tap on the map.
struct PlacePicker: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var place: Place?
    let course: Course?
    @State private var text = ""
    @State private var results: [MKMapItem] = []
    @State private var location = LocationService()
    @State private var wantsLocation = false
    @State private var camera = MapCameraPosition.automatic

    var body: some View {
        MapReader { map in
            Map(position: $camera) {
                if let course { CourseLayer(course: course, unit: .kilometres, marks: false) }
                if let place { Marker(place.name, systemImage: "house", coordinate: place.coordinate.cl).tint(.primary) }
            }
            .onTapGesture { p in
                if let c = map.convert(p, from: .local) { place = Place(name: t("Place on the map", "Plaats op de kaart"), coordinate: Coordinate(c)) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if location.denied && wantsLocation { Text(t("Allow location in the Settings app, or tap the map", "Sta locatie toe in de app Instellingen, of tik op de kaart")).font(.subheadline) }
                Button(t("Use my location", "Gebruik mijn locatie"), systemImage: "location") {
                    wantsLocation = true
                    location.start()
                }
                .buttonStyle(.bordered).controlSize(.large)
                if place != nil { MainButton(title: t("Start from here", "Vertrek vanaf hier")) { dismiss() } }
            }
            .padding(16).frame(maxWidth: .infinity).background(.bar)
        }
        .overlay(alignment: .top) {
            if !results.isEmpty {
                List(results, id: \.self) { item in
                    Button {
                        choose(Place(name: item.name ?? "Start", coordinate: Coordinate(item.placemark.coordinate)))
                    } label: {
                        VStack(alignment: .leading) {
                            Text(item.name ?? "").foregroundStyle(.primary)
                            Text(item.placemark.title ?? "").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
        }
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: t("Hotel, station or address", "Hotel, station of adres"))
        .task(id: text) {
            guard text.count > 2 else { return results = [] }
            try? await Task.sleep(for: .milliseconds(350))
            if Task.isCancelled { return }
            let r = MKLocalSearch.Request()
            r.naturalLanguageQuery = text
            if let course { r.region = MapFrame.region(course.points, room: 2) }
            results = (try? await MKLocalSearch(request: r).start())?.mapItems ?? []
        }
        .onChange(of: location.location) { _, c in
            if wantsLocation, let c { choose(Place(name: t("My location", "Mijn locatie"), coordinate: c)) }
        }
        .navigationTitle(t("You start from", "Je vertrekt vanaf")).navigationBarTitleDisplayMode(.inline)
        .onDisappear { location.stop() }
        .onAppear { if let course { camera = .region(MapFrame.region(course.points + (place.map { [$0.coordinate] } ?? []))) } }
    }

    private func choose(_ p: Place) {
        place = p
        wantsLocation = false
        location.stop()
        text = ""
        results = []
        camera = .region(.init(center: p.coordinate.cl, latitudinalMeters: 2500, longitudinalMeters: 2500))
    }
}
