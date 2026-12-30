import CheerPlanKit
import MapKit
import SwiftUI
import UniformTypeIdentifiers

/// The first plan, with one question on each screen. A race from a friend already has the answers about the race.
struct NewRaceView: View {
    @Environment(RaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingKey.unit) private var unit = DistanceUnit.local
    @AppStorage(SettingKey.travel) private var lastTravel = Data()
    @AppStorage(SettingKey.slow) private var slow = false
    var file: URL?
    var friend: Race?

    /// The course screen has the name of a race for which the list has no course.
    private enum Step: Hashable { case course(String?), runner, place, travel }

    @State private var path: [Step] = []
    @State private var name = ""
    @State private var list = RaceFiles.saved()
    @State private var search = ""
    /// The course, streets and closures from the race list.
    @State private var prepared: PreparedRace?
    @State private var course: Course?
    @State private var loaded: URL?
    @State private var runner = ""
    /// Nil: the supporter knows the finish time.
    @State private var level: Runner.Level? = .average
    @State private var finish = 4 * 3600.0
    @State private var start = Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: Date().addingTimeInterval(7 * 86_400)) ?? .now
    @State private var home: Place?
    @State private var travel = Travel(modes: [.walk])
    @State private var pickFile = false
    @State private var askLink = false
    @State private var link = ""
    @State private var problem: String?
    @State private var working: String?

    private var steps: Int { friend == nil ? 4 : 2 }
    private var runnerName: String { runner.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack(path: $path) {
            Group { if let friend { invitation(friend) } else { racePage } }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(t("Cancel", "Annuleer")) { dismiss() } } }
                .navigationDestination(for: Step.self) { step in
                    switch step {
                    case .course(let race): coursePage(race)
                    case .runner: runnerPage
                    case .place:
                        PlacePicker(place: $home, course: friend?.course ?? course) { path.append(.travel) }
                            .safeAreaInset(edge: .top, spacing: 0) { StepBar(step: steps - 1, of: steps).padding(.horizontal, 20).padding(.vertical, 8).background(.bar) }
                    case .travel: travelPage
                    }
                }
        }
        .interactiveDismissDisabled(course != nil)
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
        .alert(t("The course didn't open", "Het parcours ging niet open"), isPresented: .init(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: { Text(problem ?? "") }
        .onAppear { if let last = try? JSONDecoder().decode(Travel.self, from: lastTravel), !last.modes.isEmpty { travel = last } }
        .task { if friend == nil { list = await RaceFiles.newest() } }
        .task(id: file) {
            guard let file, file != loaded else { return }
            loaded = file
            choose(nil)
            path = [.course(nil)]
            load(file)
        }
    }

    // MARK: The race

    private var racePage: some View {
        let found = list.coming(search)
        return StepPage(title: t("Which race?", "Welke wedstrijd?"), step: 1, of: steps) {
            if found.isEmpty {
                Section { Text(t("We don't have this race yet. You can still add it yourself.", "Deze wedstrijd hebben we nog niet. Je kunt hem wel zelf toevoegen.")) }
            } else {
                Section(search.isEmpty ? t("Coming up", "Binnenkort") : t("Races", "Wedstrijden")) {
                    ForEach(found) { r in Button { Task { await pick(r) } } label: { ListedRow(race: r, unit: unit) } }
                }
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: t("Race or country", "Wedstrijd of land"))
        .safeAreaInset(edge: .bottom) {
            Button(t("My race isn't listed", "Mijn wedstrijd staat er niet bij")) {
                choose(nil)
                path.append(.course(nil))
            }
            .frame(maxWidth: .infinity, minHeight: 44).padding(.vertical, 8).background(.bar)
        }
    }

    @ViewBuilder private func coursePage(_ race: String?) -> some View {
        if let course {
            StepPage(title: t("Is this the right course?", "Is dit het goede parcours?"), step: 1, of: steps, button: t("Continue", "Ga verder")) { path.append(.runner) } content: {
                Section {
                    HStack(spacing: 16) {
                        CourseShape(course: course).stroke(Color.runner, style: .init(lineWidth: 3, lineCap: .round, lineJoin: .round)).frame(width: 44, height: 44).accessibilityHidden(true)
                        VStack(alignment: .leading) {
                            TextField(t("Name of the race", "Naam van de wedstrijd"), text: $name).font(.headline)
                            Text("\(Words.number(course.length / unit.metres)) \(unit.short)").foregroundStyle(.secondary)
                        }
                    }
                    DatePicker(t("Date", "Datum"), selection: $start, displayedComponents: .date)
                }
                Section { Button(t("Use another course", "Gebruik een ander parcours")) { self.course = nil } }
            }
        } else {
            StepPage(title: t("Add the course", "Voeg het parcours toe"), about: about(race), step: 1, of: steps) {
                Section {
                    ShareLink(item: question) { choice(t("Ask the runner or organiser", "Vraag het de loper of de organisatie"), t("We'll write the message for you", "Wij schrijven het bericht voor je"), "bubble") }
                    NavigationLink { CourseDrawing { draw($0) } } label: { choice(t("Draw it on the map", "Teken het op de kaart"), t("Tap along the streets", "Tik langs de straten"), "scribble") }
                    Button { pickFile = true } label: { choice(t("Use a course file", "Gebruik een parcoursbestand"), t("A GPX file from a watch or website", "Een GPX-bestand van een horloge of website"), "doc") }
                    Button { askLink = true } label: { choice(t("Paste a link", "Plak een link"), t("If the race website has a GPX file", "Als de website van de wedstrijd een GPX-bestand heeft"), "link") }
                }
                Section { NavigationLink(t("Where do I find a GPX file?", "Waar vind ik een GPX-bestand?")) { CourseHelp() } }
            }
        }
    }

    private func about(_ race: String?) -> String {
        if let race { return t("We don't have the course for the \(race) yet. Pick whatever's easiest.", "We hebben het parcours van de \(race) nog niet. Kies wat voor jou het makkelijkst is.") }
        return t("We need to know where the race goes. Pick whatever's easiest.", "We moeten weten waar de wedstrijd langskomt. Kies wat voor jou het makkelijkst is.")
    }

    private var question: String {
        t("Hi! I'm working out where to cheer during the race. Could you send me the course as a GPX file? It's usually on the race website, or in your running app if you saved the route. Thanks!",
          "Hoi! Ik zoek uit waar ik kan aanmoedigen tijdens de wedstrijd. Kun je me het parcours sturen als GPX-bestand? Het staat meestal op de website van de wedstrijd, of in je hardloopapp als je de route hebt bewaard. Dank je!")
    }

    private func choice(_ title: String, _ about: String, _ icon: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Color.primary)
                Text(about).font(.subheadline).foregroundStyle(Color.secondary)
            }
        } icon: { Image(systemName: icon).foregroundStyle(Color.way) }
        .frame(minHeight: 52)
    }

    // MARK: The runner

    private var runnerPage: some View {
        let who = runnerName.isEmpty ? t("your runner", "je loper") : runnerName
        return StepPage(title: t("Who are you cheering for?", "Wie moedig je aan?"), step: 2, of: steps, button: t("Continue", "Ga verder"),
                        missing: runnerName.isEmpty ? t("Add a name to continue", "Vul een naam in om verder te gaan") : nil) { path.append(.place) } content: {
            Section {
                TextField(t("Name of the runner", "Naam van de loper"), text: $runner).textContentType(.givenName).accessibilityIdentifier("runner")
                DatePicker(t("Start time", "Starttijd"), selection: $start, displayedComponents: .hourAndMinute)
            } footer: { Text(t("Big races start in waves, so ask \(who) for their own time. Use the local time at the race.", "Grote wedstrijden starten in groepen. Vraag \(who) naar de eigen starttijd. Gebruik de lokale tijd van de wedstrijd.")) }
            Section(t("How long will \(who) take?", "Hoe lang doet \(who) erover?")) {
                ChoiceRow(title: t("I know the time", "Ik weet de tijd"), isOn: level == nil) { level = nil }
                if level == nil { TimePicker(title: t("Finish time", "Eindtijd"), seconds: $finish, course: course) }
            }
            Section(t("Not sure?", "Weet je het niet?")) {
                ForEach(Runner.Level.allCases) { l in
                    ChoiceRow(title: label(l), about: t("About \(Words.duration(l.seconds(for: course?.length ?? 0)))", "Ongeveer \(Words.duration(l.seconds(for: course?.length ?? 0)))"), isOn: level == l) { level = l }
                }
            }
        }
    }

    private func label(_ l: Runner.Level) -> String {
        switch l {
        case .fast: t("Fast", "Snel")
        case .average: t("Average", "Gemiddeld")
        case .easy: t("Taking it easy", "Rustig aan")
        }
    }

    // MARK: The supporter

    private var travelPage: some View {
        StepPage(title: t("How are you getting around?", "Hoe ga je op pad?"), about: t("Pick everything you can use.", "Kies alles wat je kunt gebruiken."), step: steps, of: steps, button: t("Make my plan", "Maak mijn plan"), isBusy: working != nil) { Task { await make() } } content: {
            TravelChoices(travel: $travel, slow: $slow)
        }
    }

    private func invitation(_ race: Race) -> some View {
        StepPage(title: t("A friend sent you \(race.runnerNames)'s race", "Een vriend stuurt je de wedstrijd van \(race.runnerNames)"), button: t("Make my own plan", "Maak mijn eigen plan")) { path.append(.place) } content: {
            Section {
                Map(initialPosition: .region(MapFrame.region(race.course.points)), interactionModes: []) { CourseLayer(course: race.course, unit: unit) }
                    .frame(height: 220).listRowInsets(EdgeInsets()).accessibilityHidden(true)
                LabeledContent(race.name) { Text("\(race.start.shortDay), \(race.start.clock)") }
                ForEach(race.runners) { r in
                    LabeledContent(r.name, value: t("Expects to take \(Words.duration(r.finishSeconds)) hours", "Verwacht \(Words.duration(r.finishSeconds)) uur te lopen"))
                }
            } footer: { Text(t("Answer two questions and we'll plan your own day.", "Beantwoord twee vragen, dan plannen we jouw eigen dag.")) }
            if !race.spots.isEmpty {
                Section {
                    Button(t("Use my friend's spots", "Gebruik de plekken van mijn vriend")) {
                        store.save(race)
                        store.open = race.id
                        dismiss()
                    }
                } footer: { Text(t("Your friend picked \(race.spots.count) \(race.spots.count == 1 ? "spot" : "spots") for their own starting point and way of travelling.", "Je vriend koos \(race.spots.count) \(race.spots.count == 1 ? "plek" : "plekken") bij het eigen vertrekpunt en vervoer.")) }
            }
        }
    }

    // MARK: Work

    /// Starts again with another race, so that nothing of an earlier choice stays.
    private func choose(_ race: RaceList.Entry?) {
        course = nil
        prepared = nil
        name = race?.name ?? ""
        if let day = race?.start() { start = day }
    }

    private func pick(_ race: RaceList.Entry) async {
        guard working == nil else { return }
        choose(race)
        guard race.ready else { return path.append(.course(race.name)) }
        working = t("Getting the course", "Parcours ophalen")
        defer { working = nil }
        do {
            let file = try await RaceFiles.race(race.id, orSaved: true)
            try draw(file.course())
            prepared = file
            path.append(.runner)
        } catch PreparedRace.Failure.newerVersion {
            problem = t("Update CheerPlan to use this course.", "Werk CheerPlan bij om dit parcours te gebruiken.")
        } catch { problem = t("Check your connection and try again.", "Controleer je verbinding en probeer het opnieuw.") }
    }

    private func load(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do { try use(Data(contentsOf: url), fallback: url.deletingPathExtension().lastPathComponent) } catch { problem = t("There's no course in this file. Choose a GPX file with a track.", "Er staat geen parcours in dit bestand. Kies een GPX-bestand met een track.") }
    }

    private func use(_ data: Data, fallback: String) throws {
        let g = try GPXFile(data: data)
        if name.isEmpty { name = g.name ?? fallback }
        draw(g.course)
    }

    private func draw(_ c: Course) {
        course = c
        finish = Runner.Level.average.seconds(for: c.length)
    }

    private func fetch() async {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespaces)), url.scheme == "https" else {
            problem = t("The link has to start with https", "De link moet beginnen met https")
            return
        }
        working = t("Getting the course", "Parcours ophalen")
        defer { working = nil }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            try use(data, fallback: url.deletingPathExtension().lastPathComponent)
        } catch { problem = t("We couldn't get a GPX file from this link. Download it in Safari, then choose the file here.", "Deze link geeft geen GPX-bestand. Download het in Safari en kies het bestand hier.") }
    }

    private func make() async {
        var race: Race
        if let friend { race = friend } else {
            guard let course else { return }
            race = Race(name: name.isEmpty ? t("Race", "Wedstrijd") : name, start: start, course: course,
                        runners: [Runner(name: runnerName, finishSeconds: level?.seconds(for: course.length) ?? finish, isGuess: level == nil ? nil : true)])
            if let prepared {
                race.listed = prepared.id
                race.use(closuresOf: prepared)
                if let streets = prepared.network { try? await PlanEngine.shared.use(streets, for: race) }
            }
        }
        race.home = home
        race.travel = travel
        race.rules.slow = slow ? true : nil
        lastTravel = (try? JSONEncoder().encode(travel)) ?? Data()
        working = t("Making your plan", "Je plan maken")
        await store.savePlan(race)
        store.open = race.id
        dismiss()
    }
}

/// One question of the first plan.
struct StepPage<Content: View>: View {
    let title: String
    var about: String?
    var step: Int?
    var of = 4
    var button: String?
    /// What the supporter must still fill in.
    var missing: String?
    var isBusy = false
    var action: () -> Void = {}
    @ViewBuilder let content: Content

    var body: some View {
        Form {
            Section {} header: {
                VStack(alignment: .leading, spacing: 8) {
                    if let step { StepBar(step: step, of: of).padding(.bottom, 8) }
                    Text(title).font(.title.weight(.semibold)).foregroundStyle(Color.primary).accessibilityAddTraits(.isHeader)
                    if let about { Text(about).font(.body).foregroundStyle(Color.secondary) }
                }
                .textCase(nil).listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            }
            content
        }
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if let button {
                VStack(spacing: 8) {
                    if let missing { Text(missing).font(.subheadline).foregroundStyle(.secondary) }
                    MainButton(title: button, action: action).disabled(missing != nil || isBusy)
                }
                .padding(16).background(.bar)
            }
        }
    }
}

/// One race of the race list.
private struct ListedRow: View {
    let race: RaceList.Entry
    let unit: DistanceUnit

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 0) {
                Text(race.start()?.formatted(.dateTime.day()) ?? "").font(.headline).foregroundStyle(Color.primary)
                Text(race.start()?.formatted(.dateTime.month(.abbreviated)) ?? "").font(.caption).foregroundStyle(Color.secondary)
            }
            .frame(minWidth: 44, minHeight: 44).background(Color(.systemGray6), in: .rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(race.name).fontWeight(.medium).foregroundStyle(Color.primary)
                Text("\(Locale.current.localizedString(forRegionCode: race.country) ?? race.country), \(Words.number(race.metres / unit.metres)) \(unit.short)").font(.subheadline).foregroundStyle(Color.secondary)
            }
            Spacer(minLength: 0)
            Text(state).font(.footnote).foregroundStyle(race.ready ? Color.way : Color.secondary).multilineTextAlignment(.trailing)
        }
        .frame(minHeight: 48).contentShape(.rect)
    }

    private var state: String {
        guard race.ready else { return t("No course yet", "Nog geen parcours") }
        guard let year = race.earlierCourse else { return t("Course ready", "Parcours klaar") }
        return t("Course of \(String(year))", "Parcours van \(String(year))")
    }
}

struct StepBar: View {
    let step: Int
    let of: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...of, id: \.self) { i in Capsule().fill(i <= step ? Color.way : Color(.systemGray4)).frame(height: 4) }
        }
        .accessibilityElement().accessibilityLabel(t("Question \(step) of \(of)", "Vraag \(step) van \(of)"))
    }
}

struct ChoiceRow: View {
    let title: String
    var about: String?
    let isOn: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 12) {
                Image(systemName: isOn ? "largecircle.fill.circle" : "circle").font(.title3).foregroundStyle(isOn ? Color.way : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Color.primary)
                    if let about { Text(about).font(.subheadline).foregroundStyle(Color.secondary) }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// How the supporter travels, and how busy the day may be. A new race and the race details use the same questions.
struct TravelChoices: View {
    @Binding var travel: Travel
    @Binding var slow: Bool

    var body: some View {
        Section {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                mode(.walk, t("Walking", "Lopen"))
                mode(.cycle, t("Bike", "Fiets"))
                mode(.transit, t("Metro or train", "Metro of trein"))
                mode(.drive, t("Car", "Auto"))
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
        }
        Section {
            Toggle(isOn: $slow) {
                Text(t("We need extra time", "We hebben extra tijd nodig"))
                Text(t("With young kids, for example", "Bijvoorbeeld met jonge kinderen"))
            }
        }
        Section(t("How busy should the day be?", "Hoe druk mag de dag zijn?")) {
            busy(.calm, t("Relaxed", "Rustig"), t("Fewer spots, and time for a coffee", "Minder plekken, en tijd voor koffie"))
            busy(.normal, t("Normal", "Normaal"), t("Some time to spare on every trip", "Bij elke rit wat tijd over"))
            busy(.most, t("As many spots as possible", "Zoveel mogelijk plekken"), t("Not much time to spare", "Weinig tijd over"))
        }
    }

    private func mode(_ m: TravelMode, _ title: String) -> some View {
        let isOn = travel.modes.contains(m)
        return Button {
            // One mode always stays, because a plan needs a way to travel.
            if !isOn { travel.modes = TravelMode.allCases.filter { $0 == m || travel.modes.contains($0) } } else if travel.modes.count > 1 { travel.modes.removeAll { $0 == m } }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: m.icon).frame(width: 24)
                Text(title).fontWeight(.medium).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if isOn { Image(systemName: "checkmark").font(.footnote.weight(.semibold)) }
            }
            .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 56)
            .foregroundStyle(isOn ? Color.way : Color.primary)
            .background(isOn ? Color.way.opacity(0.1) : Color(.tertiarySystemGroupedBackground), in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(isOn ? Color.way : .clear, lineWidth: 2))
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : []).accessibilityIdentifier("mode-\(m.rawValue)")
    }

    private func busy(_ b: Travel.Busy, _ title: String, _ about: String) -> some View {
        ChoiceRow(title: title, about: about, isOn: travel.busy == b) { travel.busy = b }
    }
}

/// A race from a friend arrives as a file in a message.
struct FriendHelp: View {
    @Environment(RaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var pickFile = false

    var body: some View {
        NavigationStack {
            StepPage(title: t("Open your friend's race", "Open de wedstrijd van je vriend"),
                     about: t("Go to your friend's message and tap the race file. It opens in CheerPlan.", "Ga naar het bericht van je vriend en tik op het wedstrijdbestand. Het opent in CheerPlan."),
                     button: t("Choose a saved file", "Kies een bewaard bestand")) { pickFile = true } content: {}
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(t("Cancel", "Annuleer")) { dismiss() } } }
        }
        .presentationDetents([.medium]).presentationBackground(Color(.systemGroupedBackground))
        .fileImporter(isPresented: $pickFile, allowedContentTypes: [UTType("cbfh.cheerplan.race") ?? .data]) { result in
            if case .success(let url) = result, !store.openFile(url) { store.importError = t("This file is not a CheerPlan race.", "Dit bestand is geen wedstrijd van CheerPlan.") }
            dismiss()
        }
    }
}

struct TimePicker: View {
    @AppStorage(SettingKey.unit) private var unit = DistanceUnit.local
    let title: String
    @Binding var seconds: Double
    var course: Course?
    var minimum = 600.0

    private var hours: Binding<Int> { .init(get: { Int(seconds) / 3600 }, set: { seconds = Double($0 * 3600 + Int(seconds) % 3600) }) }
    private var minutes: Binding<Int> { .init(get: { Int(seconds) % 3600 / 60 }, set: { seconds = Double(Int(seconds) / 3600 * 3600 + $0 * 60) }) }

    private var pace: String {
        guard let course, course.length > 0 else { return "" }
        let p = Int(seconds / (course.length / unit.metres))
        return "\(p / 60):" + String(format: "%02d", p % 60) + t(" per ", " per ") + (unit == .miles ? t("mile", "mijl") : "km")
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
    /// Only for a new race: go to the next question.
    var next: (() -> Void)?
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
                if let next {
                    if place != nil { MainButton(title: t("Continue", "Ga verder")) { next() } } else {
                        Button(t("I don't know yet", "Dat weet ik nog niet")) { next() }.frame(maxWidth: .infinity, minHeight: 44)
                    }
                } else if place != nil { MainButton(title: t("Start from here", "Vertrek vanaf hier")) { dismiss() } }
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
        .navigationTitle(next == nil ? t("You start from", "Je vertrekt vanaf") : t("Where are you starting from?", "Waar vertrek je?")).navigationBarTitleDisplayMode(.inline)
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
