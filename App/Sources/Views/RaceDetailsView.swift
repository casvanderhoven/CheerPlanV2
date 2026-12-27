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
                Section(t("Race", "Wedstrijd")) {
                    TextField(t("Name", "Naam"), text: $race.name)
                    DatePicker("Start", selection: $race.start)
                }
                ForEach($race.runners) { $r in
                    Section(race.runners.count == 1 ? t("Runner", "Loper") : r.name.isEmpty ? t("New runner", "Nieuwe loper") : r.name) {
                        TextField(t("Name of the runner", "Naam van de loper"), text: $r.name)
                        TimePicker(title: t("Expected finish time", "Verwachte eindtijd"), seconds: $r.finishSeconds, course: race.course)
                        NavigationLink { PaceView(runner: $r, course: race.course) } label: {
                            LabeledContent(t("Times on the way", "Tijden onderweg"), value: r.splits == nil ? t("Even pace", "Gelijk tempo") : t("Own times", "Eigen tijden"))
                        }
                        Stepper(t("Starts \(Int(r.startOffset / 60)) min after the race start", "Start \(Int(r.startOffset / 60)) min na de start van de wedstrijd"), value: $r.startOffset, in: 0...7200, step: 300)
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
                    Menu {
                        ForEach(TravelMode.allCases) { m in Button(m.label, systemImage: m.icon) { Task { await newPlan(m) } } }
                    } label: { Label(t("Make a new plan", "Maak een nieuw plan"), systemImage: "arrow.clockwise") }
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
        if let now = store.race(race.id) { (race.closures, race.closuresChecked) = (now.closures, now.closuresChecked) }
        store.save(race)
        // The streets must reach the new start place. Without them, there is no route to the first spot.
        if race.home != home, await PlanEngine.shared.streetState(race) != .ready { store.getStreets(race.id) }
        dismiss()
    }

    private func newPlan(_ mode: TravelMode) async {
        guard isValid else { return }
        working = true
        defer { working = false }
        if let now = store.race(race.id) { (race.closures, race.closuresChecked) = (now.closures, now.closuresChecked) }
        let old = store.race(race.id)
        await store.savePlan(race, mode: mode)
        if let old, !old.spots.isEmpty { store.offerUndo(t("New plan made", "Nieuw plan gemaakt"), old) }
        dismiss()
    }
}
