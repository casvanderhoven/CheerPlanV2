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
        if course == nil { return "Add the course to continue" }
        return runner.trimmingCharacters(in: .whitespaces).isEmpty ? "Add the name of the runner to continue" : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let course {
                        HStack(spacing: 16) {
                            CourseShape(course: course).stroke(Color.runner, lineWidth: 3).frame(width: 44, height: 44)
                            VStack(alignment: .leading) {
                                TextField("Name of the race", text: $name).font(.headline)
                                Text(String(format: "%.1f km", course.length / 1000)).foregroundStyle(.secondary)
                            }
                        }
                        Button("Use another course") { self.course = nil }
                    } else {
                        Button("Choose a GPX file", systemImage: "doc") { pickFile = true }
                        Button("Paste a link to a GPX file", systemImage: "link") { askLink = true }
                    }
                } header: { Text("Where is the race?") } footer: {
                    if course == nil { Text("A GPX file holds the course. The race website often has one. You can also export a route from Strava, Komoot or Garmin.") }
                }
                Section("Who do you follow?") {
                    TextField("Name of the runner", text: $runner).textContentType(.givenName).accessibilityIdentifier("runner")
                    TimePicker(title: "Expected finish time", seconds: $finish, course: course)
                }
                Section("When does it start?") {
                    DatePicker("Start", selection: $start)
                }
                Section {
                    NavigationLink {
                        PlacePicker(place: $home, course: course)
                    } label: {
                        LabeledContent("You start from", value: home?.name ?? "Choose a place")
                    }
                    Picker("You travel by", selection: $mode) {
                        ForEach(TravelMode.allCases) { Label($0.label, systemImage: $0.icon).tag($0) }
                    }
                } header: { Text("How do you travel?") } footer: { Text("Your start place stays on this iPhone.") }
            }
            .navigationTitle("New race").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if let missing { Text(missing).font(.subheadline).foregroundStyle(.secondary) }
                    MainButton(title: "Make my plan") { Task { await make() } }.disabled(missing != nil || working != nil)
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
            .alert("Link to a GPX file", isPresented: $askLink) {
                TextField("https://", text: $link).textInputAutocapitalization(.never).keyboardType(.URL)
                Button("Cancel", role: .cancel) {}
                Button("Get the course") { Task { await fetch() } }
            }
            .alert("The course did not open", isPresented: .init(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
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
        do { try use(Data(contentsOf: url), fallback: url.deletingPathExtension().lastPathComponent) } catch { problem = "This file has no course. Choose a GPX file with a track." }
    }

    private func use(_ data: Data, fallback: String) throws {
        let g = try GPXFile(data: data)
        course = g.course
        if name.isEmpty { name = g.name ?? fallback }
        if g.course.length < 15_000 { finish = 3600 } else if g.course.length < 30_000 { finish = 7200 }
    }

    private func fetch() async {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespaces)), url.scheme == "https" else {
            problem = "The link must start with https"
            return
        }
        working = "Getting the course"
        defer { working = nil }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            try use(data, fallback: url.deletingPathExtension().lastPathComponent)
        } catch { problem = "This link does not give a GPX file. Download the file in Safari, then choose it here." }
    }

    private func make() async {
        guard let course else { return }
        var race = Race(name: name.isEmpty ? "Race" : name, start: start, course: course,
                        runners: [Runner(name: runner.trimmingCharacters(in: .whitespaces), finishSeconds: finish)], home: home)
        working = "Getting the streets around the course"
        try? await PlanEngine.shared.download(for: race)
        working = "Finding the best spots"
        race.spots = await PlanEngine.shared.suggest(race, mode: mode)
        store.save(race)
        store.open = race.id
        dismiss()
    }
}

struct TimePicker: View {
    let title: String
    @Binding var seconds: Double
    var course: Course?

    private var hours: Binding<Int> { .init(get: { Int(seconds) / 3600 }, set: { seconds = Double($0 * 3600 + Int(seconds) % 3600) }) }
    private var minutes: Binding<Int> { .init(get: { Int(seconds) % 3600 / 60 }, set: { seconds = Double(Int(seconds) / 3600 * 3600 + $0 * 60) }) }

    private var pace: String {
        guard let course, course.length > 0 else { return "" }
        let p = Int(seconds / (course.length / 1000))
        return "\(p / 60):" + String(format: "%02d", p % 60) + " per km"
    }

    var body: some View {
        DisclosureGroup {
            HStack(spacing: 0) {
                Picker("Hours", selection: hours) { ForEach(0..<12, id: \.self) { Text("\($0) h").tag($0) } }
                Picker("Minutes", selection: minutes) { ForEach(0..<60, id: \.self) { Text("\($0) min").tag($0) } }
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
        .onChange(of: seconds) { _, v in if v < 600 { seconds = 600 } }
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
                if let c = map.convert(p, from: .local) { place = Place(name: "Place on the map", coordinate: Coordinate(c)) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if location.denied && wantsLocation { Text("Allow location in the Settings app, or tap the map").font(.subheadline) }
                Button("Use my location", systemImage: "location") {
                    wantsLocation = true
                    location.start()
                }
                .buttonStyle(.bordered).controlSize(.large)
                if place != nil { MainButton(title: "Start from here") { dismiss() } }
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
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Hotel, station or address")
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
            if wantsLocation, let c { choose(Place(name: "My location", coordinate: c)) }
        }
        .navigationTitle("You start from").navigationBarTitleDisplayMode(.inline)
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
