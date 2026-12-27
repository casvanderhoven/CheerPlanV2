import CheerPlanKit
import SwiftUI

struct ShareView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingKey.unit) private var unit = DistanceUnit.kilometres
    let race: Race
    @State private var file: URL?

    private var message: String { SharedRace.message(race, unit: unit, day: { $0.day }, time: { $0.clock }) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(message.components(separatedBy: "\n").filter { !$0.hasPrefix("https") }.joined(separator: "\n")).font(.subheadline).textSelection(.enabled)
                    ShareLink("Send as a message", item: message)
                } header: { Text("For everyone") } footer: { Text("The message has a map link for each spot. Your friends do not need the app.") }
                Section {
                    if let file { ShareLink("Send the race file", item: file) } else { ProgressView() }
                } header: { Text("For friends with CheerPlan") } footer: {
                    Text("The file holds the course, the runners, your spots and the closed roads. It does not hold your start place.")
                }
            }
            .navigationTitle("Share").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task {
                let name = race.name.components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: "-")
                let url = URL.temporaryDirectory.appending(path: "\(name).cheerplan")
                if (try? SharedRace(race).data().write(to: url, options: .atomic)) != nil { file = url }
            }
        }
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingKey.unit) private var unit = DistanceUnit.kilometres
    @AppStorage(SettingKey.voice) private var voice = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Distance", selection: $unit) {
                        Text("Kilometres").tag(DistanceUnit.kilometres)
                        Text("Miles").tag(DistanceUnit.miles)
                    }
                    Toggle("Speak the directions", isOn: $voice)
                }
                Section("Privacy") {
                    Text("Your races, your location and your start place stay on this iPhone. To get the streets, CheerPlan sends the area of the race to the OpenStreetMap service. That area includes your start place, but not your name. For a race in the Netherlands, CheerPlan downloads the complete file with road closures. NDW, the owner of the file, does not learn where your race is.")
                        .font(.subheadline)
                }
                Section("Map data") {
                    Link("Streets: © OpenStreetMap contributors", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                    Link("Dutch road closures: NDW", destination: URL(string: "https://www.ndw.nu")!)
                    Link("Example race: Overture Maps Foundation", destination: URL(string: "https://overturemaps.org")!)
                }
            }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
