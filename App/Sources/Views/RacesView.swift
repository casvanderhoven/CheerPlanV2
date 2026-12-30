import CheerPlanKit
import SwiftUI

struct RacesView: View {
    @Environment(RaceStore.self) private var store
    @State private var path: [UUID] = []
    @State private var newRace: NewRace?
    @State private var showSettings = false
    @State private var showFriend = false
    @Environment(\.scenePhase) private var scenePhase

    /// The ID stays the same, so a file that arrives while the screen is open goes to that screen.
    private struct NewRace: Identifiable {
        var id: String { friend?.id.uuidString ?? "new" }
        var file: URL?
        var friend: Race?
    }

    var body: some View {
        @Bindable var store = store
        NavigationStack(path: $path) {
            Group {
                if store.races.isEmpty { empty } else { list }
            }
            .safeAreaInset(edge: .bottom) { UndoBar() }
            .navigationTitle(store.races.isEmpty ? "" : t("Races", "Wedstrijden")).navigationBarTitleDisplayMode(store.races.isEmpty ? .inline : .automatic)
            .navigationDestination(for: UUID.self) { PlanView(id: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(t("Settings", "Instellingen"), systemImage: "gearshape") { showSettings = true }
                }
                if !store.races.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) { Button(t("New race", "Nieuwe wedstrijd"), systemImage: "plus") { newRace = NewRace() } }
                }
            }
        }
        .sheet(item: $newRace) { NewRaceView(file: $0.file, friend: $0.friend) }
        .sheet(isPresented: $showFriend) { FriendHelp() }
        .onAppear { store.adaptToClock() }
        .onChange(of: scenePhase) { _, p in if p == .active { store.adaptToClock() } }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in store.adaptToClock() }
        .onChange(of: store.received) { _, race in
            guard let race else { return }
            store.received = nil
            showSettings = false
            showFriend = false
            path = []
            newRace = NewRace(friend: race)
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .onChange(of: store.open) { _, id in
            guard let id else { return }
            path = [id]
            store.open = nil
        }
        .onOpenURL { url in
            if !store.openFile(url) {
                // Close other screens first, because only one sheet can be open.
                showSettings = false
                path = []
                newRace = NewRace(file: url)
            }
        }
        .alert("CheerPlan", isPresented: .init(get: { store.importError != nil }, set: { if !$0 { store.importError = nil } })) {
            Button("OK") {}
        } message: { Text(store.importError ?? "") }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 0) {
            StartPicture().frame(maxHeight: .infinity).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 12) {
                Text(t("See your runner more than once", "Zie je loper vaker dan één keer")).font(.largeTitle.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(t("CheerPlan works out where to stand, when to leave and how to get there.", "CheerPlan rekent uit waar je kunt staan, wanneer je weg moet en hoe je er komt.")).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true).padding(.top, 24)
            VStack(spacing: 4) {
                MainButton(title: t("Add a race", "Voeg een wedstrijd toe")) { newRace = NewRace(file: ProcessInfo.processInfo.arguments.contains("-test-course") ? ExampleRace.courseFile : nil) }
                Button(t("A friend sent me a race", "Ik heb een wedstrijd van een vriend")) { showFriend = true }.frame(maxWidth: .infinity, minHeight: 44)
                Button(t("See an example", "Bekijk een voorbeeld")) { Task { await store.addExample() } }.frame(maxWidth: .infinity, minHeight: 44)
            }
            .padding(.top, 24)
        }
        .padding(.horizontal, 20).padding(.bottom, 8)
    }

    private var list: some View {
        List {
            ForEach(store.sorted) { race in
                NavigationLink(value: race.id) { RaceRow(race: race) }
            }
            .onDelete { rows in rows.map { store.sorted[$0].id }.forEach(store.delete) }
        }
    }
}

private struct RaceRow: View {
    let race: Race

    private var state: String {
        if race.session?.phase == .finished {
            let n = race.session?.sightings.count ?? 0
            return t("You saw \(race.runnerNames) \(n) \(n == 1 ? "time" : "times")", "Je zag \(race.runnerNames) \(n) keer")
        }
        if race.session != nil { return t("Race day is in progress", "De wedstrijddag is bezig") }
        return race.spots.isEmpty ? t("No spots yet", "Nog geen plekken") : t("\(race.spots.count) \(race.spots.count == 1 ? "spot" : "spots") to see \(race.runnerNames)", "\(race.spots.count) \(race.spots.count == 1 ? "plek" : "plekken") om \(race.runnerNames) te zien")
    }

    var body: some View {
        HStack(spacing: 16) {
            CourseShape(course: race.course).stroke(Color.runner, style: .init(lineWidth: 3, lineCap: .round, lineJoin: .round))
                .frame(width: 48, height: 48).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(race.name).font(.headline)
                Text("\(race.start.day), \(race.start.clock)").font(.subheadline)
                Text(state).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// The example course with three spots. It works without a network connection.
private struct StartPicture: View {
    private static let race = try? ExampleRace.race(start: .now)

    var body: some View {
        if let course = Self.race?.course {
            GeometryReader { g in
                let area = CGRect(origin: .zero, size: g.size).insetBy(dx: 24, dy: 24), place = CourseShape.map(course, in: area)
                CourseShape(course: course).path(in: area).stroke(Color.runner, style: .init(lineWidth: 5, lineCap: .round, lineJoin: .round))
                ForEach(Array([1000, 10_000, course.length].enumerated()), id: \.offset) { i, m in
                    SpotNumber(number: i + 1, size: 36).position(place(course.coordinate(at: m))).offset(x: i == 0 ? -20 : i == 2 ? 20 : 0)
                }
            }
        }
    }
}

struct CourseShape: Shape {
    let course: Course

    /// The place of a coordinate in a picture of the course.
    static func map(_ course: Course, in rect: CGRect) -> (Coordinate) -> CGPoint {
        let plane = LocalPlane(origin: course.points[0]), p = course.points.map(plane.point)
        let x0 = p.map(\.x).min() ?? 0, x1 = p.map(\.x).max() ?? 1, y0 = p.map(\.y).min() ?? 0, y1 = p.map(\.y).max() ?? 1
        let k = min(rect.width / max(1, x1 - x0), rect.height / max(1, y1 - y0))
        let dx = rect.midX - (x0 + x1) / 2 * k, dy = rect.midY + (y0 + y1) / 2 * k
        return { c in
            let v = plane.point(c)
            return CGPoint(x: v.x * k + dx, y: dy - v.y * k)
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addLines(course.points.map(Self.map(course, in: rect)))
        return path
    }
}
