import CheerPlanKit
import SwiftUI

struct ShareView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingKey.unit) private var unit = DistanceUnit.local
    let race: Race
    @State private var file: URL?

    private var message: String { SharedRace.message(race, unit: unit, day: { $0.day }, time: { $0.clock }) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(message.components(separatedBy: "\n").filter { !$0.hasPrefix("https") }.joined(separator: "\n")).font(.subheadline).textSelection(.enabled)
                    ShareLink(t("Send as a message", "Stuur als bericht"), item: message)
                } header: { Text(t("For everyone", "Voor iedereen")) } footer: { Text(t("The message has a map link for each spot. Your friends do not need the app.", "Het bericht heeft een kaartlink voor elke plek. Je vrienden hebben de app niet nodig.")) }
                Section {
                    if let file { ShareLink(t("Send the race file", "Stuur het wedstrijdbestand"), item: file) } else { ProgressView() }
                } header: { Text(t("For friends with CheerPlan", "Voor vrienden met CheerPlan")) } footer: {
                    Text(t("The file holds the course, the runners, your spots and the closed roads. It does not hold your start place.", "Het bestand bevat het parcours, de lopers, je plekken en de wegen die jij hebt afgesloten. Je vertrekpunt zit er niet in."))
                }
            }
            .navigationTitle(t("Share", "Deel")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(t("Done", "Klaar")) { dismiss() } } }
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
    @AppStorage(SettingKey.unit) private var unit = DistanceUnit.local
    @AppStorage(SettingKey.voice) private var voice = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(t("Distance", "Afstand"), selection: $unit) {
                        Text(t("Kilometres", "Kilometers")).tag(DistanceUnit.kilometres)
                        Text(t("Miles", "Mijlen")).tag(DistanceUnit.miles)
                    }
                    Toggle(t("Speak the directions", "Spreek de route uit"), isOn: $voice)
                }
                Section(t("Privacy", "Privacy")) {
                    Text(t("Your races and your exact starting point stay on this iPhone. To get the streets, CheerPlan sends the area of the race to an OpenStreetMap service. That area includes your starting point, rounded to about 1 km, and never your name. Apple handles the map, any address you search for, and the travel times for metro and train. For a race in the Netherlands, CheerPlan downloads the complete file with road closures. NDW, the owner of the file, does not learn where your race is.", "Je wedstrijden en je precieze vertrekpunt blijven op deze iPhone. Om de straten op te halen, stuurt CheerPlan het gebied van de wedstrijd naar een dienst van OpenStreetMap. Daar zit je vertrekpunt bij, afgerond op ongeveer 1 km, en nooit je naam. Apple verzorgt de kaart, het zoeken naar adressen en de reistijden voor metro en trein. Voor een wedstrijd in Nederland downloadt CheerPlan het hele bestand met afsluitingen. NDW, de eigenaar van het bestand, ziet niet waar je wedstrijd is."))
                        .font(.subheadline)
                }
                Section(t("Map data", "Kaartgegevens")) {
                    Link(t("Streets: © OpenStreetMap contributors", "Straten: © OpenStreetMap-bijdragers"), destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                    Link(t("Dutch road closures: NDW", "Afsluitingen in Nederland: NDW"), destination: URL(string: "https://www.ndw.nu")!)
                    Link(t("Example race: Overture Maps Foundation", "Voorbeeldwedstrijd: Overture Maps Foundation"), destination: URL(string: "https://overturemaps.org")!)
                }
            }
            .navigationTitle(t("Settings", "Instellingen")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(t("Done", "Klaar")) { dismiss() } } }
        }
    }
}
