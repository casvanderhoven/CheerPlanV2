import CheerPlanKit
import MapKit
import SwiftUI

/// Where a supporter can find the course as a GPX file.
struct CourseHelp: View {
    var body: some View {
        List {
            Section {
                Text(t("Look on the website of the race, on the page about the course. Search for \"GPX\". Save the file on this iPhone and choose it in CheerPlan.",
                       "Kijk op de website van de wedstrijd, op de pagina over het parcours. Zoek op \"GPX\". Bewaar het bestand op deze iPhone en kies het in CheerPlan."))
            } header: { Text(t("Website of the race", "Website van de wedstrijd")) }
            Section {
                Text(t("Open the website of Strava in Safari and find an activity of a person who ran the same race. Choose the menu with three dots, then \"Export GPX\". The Strava app does not have this option.",
                       "Open de website van Strava in Safari en zoek een activiteit van iemand die dezelfde wedstrijd liep. Kies het menu met drie punten en dan \"Export GPX\". De app van Strava heeft deze optie niet."))
            } header: { Text("Strava") }
            Section {
                Text(t("Open a saved route and choose \"Download GPX file\". Komoot can ask you to unlock the region first.",
                       "Open een bewaarde route en kies \"GPX-bestand downloaden\". Komoot kan vragen om eerst de regio te ontgrendelen."))
            } header: { Text("Komoot") }
            Section {
                Text(t("Ask the runner. Many runners have the course on their watch and can send you the GPX file.",
                       "Vraag het de loper. Veel lopers hebben het parcours op hun horloge en kunnen je het GPX-bestand sturen."))
            } header: { Text(t("The runner", "De loper")) }
            Section {
                Text(t("If you find no file, go back and choose \"Draw the course on the map\".", "Vind je geen bestand? Ga terug en kies \"Teken het parcours op de kaart\"."))
            }
        }
        .navigationTitle(t("Find the course", "Vind het parcours")).navigationBarTitleDisplayMode(.inline)
    }
}

/// Draw a course with taps on the map. Between two taps, the line follows the streets.
struct CourseDrawing: View {
    @Environment(\.dismiss) private var dismiss
    let use: (Course) -> Void

    /// Each tap gives one part of the line.
    @State private var parts: [[Coordinate]] = []
    @State private var camera = MapCameraPosition.userLocation(fallback: .automatic)
    @State private var text = ""
    @State private var isBusy = false
    @State private var followsStreets = true

    private var line: [Coordinate] { parts.flatMap { $0 } }
    private var course: Course? { try? Course(points: line) }

    var body: some View {
        MapReader { reader in
            Map(position: $camera) {
                if line.count > 1 { MapPolyline(coordinates: line.map(\.cl)).stroke(Color.runner, style: .init(lineWidth: 5, lineCap: .round, lineJoin: .round)) }
                if let first = line.first { Marker("Start", systemImage: "flag", coordinate: first.cl).tint(Color.runner) }
                if parts.count > 1, let last = line.last {
                    Annotation("", coordinate: last.cl) { Circle().fill(Color.runner).frame(width: 18, height: 18).overlay(Circle().strokeBorder(.white, lineWidth: 3)) }
                }
            }
            .onTapGesture { p in
                if !isBusy, let c = reader.convert(p, from: .local) { Task { await add(Coordinate(c)) } }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(parts.isEmpty ? t("Tap the start of the race", "Tik op de start van de wedstrijd") : Words.number((course?.length ?? 0) / 1000) + " km").font(.headline).monospacedDigit()
                    if isBusy { ProgressView() }
                    Spacer()
                    if !parts.isEmpty { Button(t("Undo", "Herstel"), systemImage: "arrow.uturn.backward") { parts.removeLast() }.disabled(isBusy).frame(minHeight: 44) }
                }
                // This part is always visible, so that the map does not move after the first tap.
                Group {
                    Text(t("Tap along the course, at each corner where the line goes the wrong way. End at the finish.", "Tik langs het parcours, bij elke hoek waar de lijn verkeerd gaat. Eindig bij de finish.")).font(.subheadline).foregroundStyle(.secondary)
                    Toggle(t("Follow the streets", "Volg de straten"), isOn: $followsStreets).font(.subheadline)
                    MainButton(title: t("Use this course", "Gebruik dit parcours")) {
                        guard let course else { return }
                        use(course)
                        dismiss()
                    }
                    .disabled((course?.length ?? 0) < 1000 || isBusy)
                }
            }
            .padding(16).background(.bar)
        }
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: t("Town or address", "Plaats of adres"))
        .onSubmit(of: .search) { Task { await search() } }
        .navigationTitle(t("Draw the course", "Teken het parcours")).navigationBarTitleDisplayMode(.inline)
    }

    private func add(_ c: Coordinate) async {
        guard let last = line.last else { return parts = [[c]] }
        isBusy = true
        defer { isBusy = false }
        var part = [c]
        if followsStreets, last.distance(to: c) > 30 {
            let r = MKDirections.Request()
            r.source = MKMapItem(placemark: .init(coordinate: last.cl))
            r.destination = MKMapItem(placemark: .init(coordinate: c.cl))
            r.transportType = .walking
            // Without an answer, or with a long detour, a straight line is better.
            if let route = try? await MKDirections(request: r).calculate().routes.first, route.distance < last.distance(to: c) * 2 + 200 {
                var points = [CLLocationCoordinate2D](repeating: .init(), count: route.polyline.pointCount)
                route.polyline.getCoordinates(&points, range: NSRange(location: 0, length: points.count))
                part = points.map(Coordinate.init) + [c]
            }
        }
        parts.append(part)
    }

    private func search() async {
        let r = MKLocalSearch.Request()
        r.naturalLanguageQuery = text
        guard let item = (try? await MKLocalSearch(request: r).start())?.mapItems.first else { return }
        camera = .region(.init(center: item.placemark.coordinate, latitudinalMeters: 4000, longitudinalMeters: 4000))
    }
}
