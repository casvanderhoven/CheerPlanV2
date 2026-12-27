import CheerPlanKit
import SwiftUI

/// The expected times on the way, for a runner who does not run at an even pace.
struct PaceView: View {
    @AppStorage(SettingKey.unit) private var unit = DistanceUnit.kilometres
    @Binding var runner: Runner
    let course: Course

    private var half: Double { course.length / 2 }

    /// The second half minus the first half, in minutes.
    private var slower: Binding<Int> {
        .init(get: { Int(((runner.finishSeconds - 2 * runner.planned(at: half, length: course.length)) / 60).rounded()) },
              set: { runner.splits = $0 == 0 ? nil : [.init(metres: half, seconds: (runner.finishSeconds - Double($0) * 60) / 2)] })
    }

    private var limit: Int { max(2, Int(runner.finishSeconds / 60 / 4) / 2 * 2) }

    var body: some View {
        Form {
            Section {
                Stepper(words, value: slower, in: -limit...limit, step: 2)
            } footer: { Text(t("This choice replaces the times below.", "Deze keuze vervangt de tijden hieronder.")) }
            Section(t("Time after the start of \(runner.name)", "Tijd na de start van \(runner.name)")) {
                ForEach(course.timingMarks(unit), id: \.self) { m in
                    TimePicker(title: Words.mark(m, of: course, unit: unit), seconds: time(at: m), minimum: 60)
                    if isWrong(m) {
                        Text(t("This time does not fit between the other times, so CheerPlan does not use it.", "Deze tijd past niet tussen de andere tijden. CheerPlan gebruikt de tijd niet.")).font(.subheadline).foregroundStyle(.red)
                    }
                }
                LabeledContent("Finish", value: Words.duration(runner.finishSeconds)).monospacedDigit()
            }
            if runner.splits != nil {
                Section { Button(t("Use an even pace", "Gebruik een gelijk tempo")) { runner.splits = nil } }
            }
        }
        .navigationTitle(t("Times on the way", "Tijden onderweg")).navigationBarTitleDisplayMode(.inline)
    }

    private var words: String {
        let n = slower.wrappedValue
        if n == 0 { return t("Both halves take the same time", "Beide helften duren even lang") }
        return n > 0 ? t("Second half \(n) min slower", "Tweede helft \(n) min langzamer") : t("Second half \(-n) min faster", "Tweede helft \(-n) min sneller")
    }

    private func own(_ m: Double) -> Runner.Split? { runner.splits?.first { abs($0.metres - m) < 1 } }

    private func isWrong(_ m: Double) -> Bool { own(m).map { abs(runner.planned(at: m, length: course.length) - $0.seconds) > 1 } ?? false }

    private func time(at m: Double) -> Binding<Double> {
        .init(get: { own(m)?.seconds ?? runner.planned(at: m, length: course.length) },
              set: { v in runner.splits = (runner.splits ?? []).filter { abs($0.metres - m) >= 1 } + [.init(metres: m, seconds: v)] })
    }
}
