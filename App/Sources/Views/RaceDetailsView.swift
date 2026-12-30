import CheerPlanKit
import SwiftUI

struct RaceDetailsView: View {
    @Environment(RaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var race: Race
    @State private var working = false
    @State private var travel: Travel
    @State private var slow: Bool
    private let home: Place?

    init(race: Race) {
        _race = State(initialValue: race)
        home = race.home
        // An older race has no travel choices. The spots show them.
        let used = TravelMode.allCases.filter { m in race.spots.contains { $0.mode == m } }
        _travel = State(initialValue: race.travel ?? Travel(modes: used.isEmpty ? [.walk] : used))
        _slow = State(initialValue: race.rules.slow == true)
    }

    private var isValid: Bool { !race.runners.isEmpty && race.runners.allSatisfy { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty } }

    var body: some View {
        NavigationStack {
            Form {
                Section(t("Race", "Wedstrijd")) {
                    TextField(t("Name", "Naam"), text: $race.name)
                    DatePicker("Start", selection: $race.start)
                }
                ForEach($race.runners) { $r in
                    Section(race.runners.count == 1 ? t("Runner", "Loper") : r.name.isEmpty ? t("New runner", "Nieuwe loper") : r.name) {
                        TextField(t("Name of the runner", "Naam van de loper"), text: $r.name)
                        TimePicker(title: t("Expected finish time", "Verwachte eindtijd"), seconds: .init(get: { r.finishSeconds }, set: { (r.finishSeconds, r.isGuess) = ($0, nil) }), course: race.course)
                        NavigationLink { PaceView(runner: $r, course: race.course) } label: {
                            LabeledContent(t("Times on the way", "Tijden onderweg"), value: r.splits == nil ? t("Even pace", "Gelijk tempo") : t("Own times", "Eigen tijden"))
                        }
                        // Large races start in waves.
                        DatePicker(t("Starts at", "Start om"), selection: .init(get: { race.start.addingTimeInterval(r.startOffset) }, set: { r.startOffset = max(0, $0.timeIntervalSince(race.start)) }),
                                   in: race.start...race.start.addingTimeInterval(4 * 3600), displayedComponents: .hourAndMinute)
                        if race.runners.count > 1 {
                            Button(t("Remove this runner", "Verwijder deze loper"), role: .destructive) { race.runners.removeAll { $0.id == r.id } }
                        }
                    }
                }
                Section {
                    Button(t("Add a runner", "Voeg een loper toe"), systemImage: "plus") { race.runners.append(Runner(name: "", finishSeconds: race.runners.first?.finishSeconds ?? 14_400)) }
                } footer: { Text(t("CheerPlan then arrives before the first runner and leaves after the last runner.", "CheerPlan komt dan aan voor de eerste loper en vertrekt na de laatste loper.")) }
                Section(t("You", "Jij")) {
                    NavigationLink { PlacePicker(place: $race.home, course: race.course) } label: { LabeledContent(t("You start from", "Je vertrekt vanaf"), value: race.home?.name ?? t("Choose a place", "Kies een plaats")) }
                    NavigationLink {
                        Form { TravelChoices(travel: $travel, slow: $slow) }
                            .navigationTitle(t("Getting around", "Vervoer")).navigationBarTitleDisplayMode(.inline)
                            .safeAreaInset(edge: .bottom) { MainButton(title: t("Make a new plan", "Maak een nieuw plan")) { Task { await newPlan() } }.disabled(!isValid || working).padding(16).background(.bar) }
                    } label: { LabeledContent(t("Getting around", "Vervoer"), value: travel.modes.map(\.label).joined(separator: ", ")) }
                }
            }
            .disabled(working)
            .overlay { if working { ProgressView().controlSize(.large) } }
            .navigationTitle(t("Race details", "Gegevens van de wedstrijd")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(t("Cancel", "Annuleer")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(t("Save", "Bewaar")) { Task { await save() } }.disabled(!isValid || working) }
            }
        }
    }

    private func save() async {
        // Sightings belong to the old times when the start changes before race day.
        if race.session?.phase == .leave { race.session = nil }
        // Official closures can arrive while this screen is open.
        if let now = store.race(race.id) { (race.closures, race.closuresChecked, race.listCheck) = (now.closures, now.closuresChecked, now.listCheck) }
        store.save(race)
        // The streets must reach the new start place. Without them, there is no route to the first spot.
        if race.home != home, await PlanEngine.shared.streetState(race) != .ready { store.getStreets(race.id) }
        dismiss()
    }

    private func newPlan() async {
        guard isValid else { return }
        working = true
        defer { working = false }
        if let now = store.race(race.id) { (race.closures, race.closuresChecked, race.listCheck) = (now.closures, now.closuresChecked, now.listCheck) }
        let old = store.race(race.id)
        race.travel = travel
        race.rules.slow = slow ? true : nil
        await store.savePlan(race)
        if let old, !old.spots.isEmpty { store.offerUndo(t("New plan made", "Nieuw plan gemaakt"), old) }
        dismiss()
    }
}
