import CheerPlanKit
import SwiftUI

/// A time from the tracker app of the race or from a friend. It corrects all later times of this runner.
struct AddTimeView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingKey.unit) private var unit = DistanceUnit.kilometres
    let race: Race
    let now: Date
    let save: (Runner, Double, Date) -> Void

    @State private var runner: UUID?
    @State private var metres = 0.0
    @State private var time = Date()

    /// False until the supporter changes something, so that the sheet does not open with an error.
    @State private var changed = false

    /// The marks of the race, and the spots of the plan. A friend can be at one of them.
    private var marks: [Double] {
        let all = race.course.timingMarks(unit)
        return (all + race.spots.map(\.metres).filter { s in s < race.course.length - 100 && !all.contains { abs($0 - s) < 100 } }).sorted()
    }
    private var chosen: Runner? { race.runners.first { $0.id == runner } ?? race.runners.first }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if race.runners.count > 1 {
                        Picker(t("Runner", "Loper"), selection: .init(get: { chosen?.id }, set: {
                            runner = $0
                            guess()
                        })) { ForEach(race.runners) { Text($0.name).tag(Optional($0.id)) } }
                    }
                    Picker(t("Passed", "Gepasseerd"), selection: .init(get: { metres }, set: {
                        metres = $0
                        changed = true
                        guessTime()
                    })) { ForEach(marks, id: \.self) { Text(Words.mark($0, of: race.course, unit: unit)).tag($0) } }
                    DatePicker(t("Time of day", "Tijdstip"), selection: .init(get: { time }, set: { (time, changed) = ($0, true) }), displayedComponents: .hourAndMinute)
                } footer: {
                    if let chosen {
                        Text(isValid || !changed ? t("Look for the last time of \(chosen.name) in the tracker app of the race. CheerPlan corrects all later times.", "Zoek de laatste tijd van \(chosen.name) in de tracker-app van de wedstrijd. CheerPlan past alle latere tijden aan.")
                             : t("\(chosen.name) cannot be there at \(time.clock). Check the place and the time.", "\(chosen.name) kan daar niet om \(time.clock) zijn. Controleer de plaats en de tijd."))
                            .foregroundStyle(isValid || !changed ? Color.secondary : Color.red)
                    }
                }
            }
            .navigationTitle(t("Add a time", "Voeg een tijd toe")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(t("Cancel", "Annuleer")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("Save", "Bewaar")) {
                        guard let chosen else { return }
                        save(chosen, metres, time)
                        dismiss()
                    }
                    .disabled(!isValid)
                }
            }
            .onAppear { guess() }
        }
        .presentationDetents([.medium, .large])
    }

    private var isValid: Bool { chosen.map { race.accepts(time, at: metres, for: $0, now: now) } ?? false }

    /// Start with the last mark that this runner should have passed, so that few taps are necessary.
    private func guess() {
        guard let chosen else { return }
        metres = marks.last { race.arrival(of: chosen, at: $0) <= now } ?? marks.first ?? race.course.length
        guessTime()
    }

    private func guessTime() {
        guard let chosen else { return }
        time = min(now, race.arrival(of: chosen, at: metres))
    }
}
