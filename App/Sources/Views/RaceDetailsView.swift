import CheerPlanKit
import SwiftUI

struct RaceDetailsView: View {
    @Environment(RaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var race: Race
    @State private var working = false
    private let home: Place?

    init(race: Race) {
        _race = State(initialValue: race)
        home = race.home
    }

    private var isValid: Bool { !race.runners.isEmpty && race.runners.allSatisfy { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty } }

    var body: some View {
        NavigationStack {
            Form {
                Section("Race") {
                    TextField("Name", text: $race.name)
                    DatePicker("Start", selection: $race.start)
                }
                ForEach($race.runners) { $r in
                    Section(race.runners.count == 1 ? "Runner" : r.name.isEmpty ? "New runner" : r.name) {
                        TextField("Name of the runner", text: $r.name)
                        TimePicker(title: "Expected finish time", seconds: $r.finishSeconds, course: race.course)
                        Stepper("Starts \(Int(r.startOffset / 60)) min after the race start", value: $r.startOffset, in: 0...7200, step: 300)
                        if race.runners.count > 1 {
                            Button("Remove this runner", role: .destructive) { race.runners.removeAll { $0.id == r.id } }
                        }
                    }
                }
                Section {
                    Button("Add a runner", systemImage: "plus") { race.runners.append(Runner(name: "", finishSeconds: race.runners.first?.finishSeconds ?? 14_400)) }
                } footer: { Text("CheerPlan then arrives before the first runner and leaves after the last runner.") }
                Section("You") {
                    NavigationLink { PlacePicker(place: $race.home, course: race.course) } label: { LabeledContent("You start from", value: race.home?.name ?? "Choose a place") }
                    Menu {
                        ForEach(TravelMode.allCases) { m in Button(m.label, systemImage: m.icon) { Task { await newPlan(m) } } }
                    } label: { Label("Make a new plan", systemImage: "arrow.clockwise") }
                }
            }
            .disabled(working)
            .overlay {
                if working {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Getting the streets").font(.subheadline)
                    }
                    .padding(24).background(.regularMaterial, in: .rect(cornerRadius: 16))
                }
            }
            .navigationTitle("Race details").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { Task { await saveWithStreets() } }.disabled(!isValid || working) }
            }
        }
    }

    /// The streets must reach the new start place. Without them, there is no route to the first spot.
    private func saveWithStreets() async {
        if race.home != home { await getStreets() }
        save()
    }

    private func getStreets() async {
        guard await PlanEngine.shared.streetState(race) != .ready else { return }
        working = true
        defer { working = false }
        // If this fails, the plan shows a button to try again.
        try? await PlanEngine.shared.download(for: race)
    }

    private func save() {
        // Sightings belong to the old times when the start changes before race day.
        if race.session?.phase == .leave { race.session = nil }
        // Official closures can arrive while this screen is open.
        if let now = store.race(race.id) { (race.closures, race.closuresChecked) = (now.closures, now.closuresChecked) }
        store.save(race)
        dismiss()
    }

    private func newPlan(_ mode: TravelMode) async {
        guard isValid else { return }
        working = true
        defer { working = false }
        await getStreets()
        working = true
        race.spots = await PlanEngine.shared.suggest(race, mode: mode)
        race.session = nil
        save()
    }
}
