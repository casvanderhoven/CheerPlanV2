import CheerPlanKit
import SwiftUI

struct RacesView: View {
    @Environment(RaceStore.self) private var store
    @State private var path: [UUID] = []
    @State private var newRace: NewRace?
    @State private var showSettings = false

    /// The ID stays the same, so a file that arrives while the screen is open goes to that screen.
    private struct NewRace: Identifiable {
        let id = "new"
        var file: URL?
    }

    var body: some View {
        @Bindable var store = store
        NavigationStack(path: $path) {
            Group {
                if store.races.isEmpty { empty } else { list }
            }
            .navigationTitle("Races")
            .navigationDestination(for: UUID.self) { PlanView(id: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") { showSettings = true }
                }
                if !store.races.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) { Button("New race", systemImage: "plus") { newRace = NewRace() } }
                }
            }
        }
        .sheet(item: $newRace) { NewRaceView(file: $0.file) }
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
        ContentUnavailableView {
            Label("See your runner more often", systemImage: "figure.run")
        } description: {
            Text("Add the course of a race. CheerPlan shows where to stand, when to leave and how to get there.")
        } actions: {
            VStack(spacing: 12) {
                MainButton(title: "Add a race") { newRace = NewRace() }
                Button("Try an example race") { Task { await store.addExample() } }.controlSize(.large)
            }
            .frame(maxWidth: 280)
        }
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
            return "You saw \(race.runnerNames) \(n) \(n == 1 ? "time" : "times")"
        }
        if race.session != nil { return "Race day is in progress" }
        return race.spots.isEmpty ? "No spots yet" : "\(race.spots.count) \(race.spots.count == 1 ? "spot" : "spots") to see \(race.runnerNames)"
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

struct CourseShape: Shape {
    let course: Course

    func path(in rect: CGRect) -> Path {
        let plane = LocalPlane(origin: course.points[0]), p = course.points.map(plane.point)
        let x0 = p.map(\.x).min() ?? 0, x1 = p.map(\.x).max() ?? 1, y0 = p.map(\.y).min() ?? 0, y1 = p.map(\.y).max() ?? 1
        let k = min(rect.width / max(1, x1 - x0), rect.height / max(1, y1 - y0))
        let dx = rect.midX - (x0 + x1) / 2 * k, dy = rect.midY + (y0 + y1) / 2 * k
        var path = Path()
        path.addLines(p.map { CGPoint(x: $0.x * k + dx, y: dy - $0.y * k) })
        return path
    }
}
