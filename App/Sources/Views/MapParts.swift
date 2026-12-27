import CheerPlanKit
import MapKit
import SwiftUI

extension Coordinate {
    var cl: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
    init(_ c: CLLocationCoordinate2D) { self.init(lat: c.latitude, lon: c.longitude) }
}

enum MapFrame {
    /// The area around a line, with room at the edges.
    static func region(_ all: [Coordinate], room: Double = 1.25) -> MKCoordinateRegion {
        let lats = all.map(\.lat), lons = all.map(\.lon)
        guard let s = lats.min(), let n = lats.max(), let w = lons.min(), let e = lons.max() else { return MKCoordinateRegion(.world) }
        return MKCoordinateRegion(center: .init(latitude: (s + n) / 2, longitude: (w + e) / 2),
                                  span: .init(latitudeDelta: max(0.004, (n - s) * room), longitudeDelta: max(0.004, (e - w) * room)))
    }
}

/// The number of a spot. It looks the same on the map, in the plan and on race day.
struct SpotNumber: View {
    let number: Int
    var size: CGFloat = 28
    var result: Result?

    enum Result { case seen, missed }

    var body: some View {
        ZStack {
            Circle().fill(result == .missed ? Color.secondary : Color.primary)
            if let result {
                Image(systemName: result == .seen ? "checkmark" : "xmark").font(.system(size: size * 0.42, weight: .semibold))
            } else {
                Text("\(number)").font(.system(size: size * 0.5, weight: .semibold)).monospacedDigit()
            }
        }
        .foregroundStyle(Color(.systemBackground))
        .frame(width: size, height: size)
        .overlay(Circle().strokeBorder(Color(.systemBackground), lineWidth: 2))
        .accessibilityElement()
        .accessibilityLabel(t("Spot \(number)", "Plek \(number)"))
    }
}

/// The spots of a race. Spots that are close together stand side by side, so that each number is visible.
struct SpotLayer: MapContent {
    let race: Race
    var size: CGFloat = 28
    var times = false
    /// Metres on the ground for one point on the screen.
    let scale: Double
    /// The spot, the place of the finger on the screen, and true at the end.
    var onDrag: ((Int, CGPoint, Bool) -> Void)?

    private var places: [Coordinate] { race.spots.map { race.course.coordinate(at: $0.metres) } }

    private func shift(_ i: Int, _ all: [Coordinate]) -> CGFloat {
        let group = all.indices.filter { all[$0].distance(to: all[i]) < Double(size + (times ? 12 : 0)) * scale }.sorted { (all[$0].lon, $0) < (all[$1].lon, $1) }
        guard group.count > 1, let n = group.firstIndex(of: i) else { return 0 }
        return (CGFloat(n) - CGFloat(group.count - 1) / 2) * (size + (times ? 12 : 0))
    }

    var body: some MapContent {
        let all = places
        ForEach(Array(race.spots.enumerated()), id: \.element.id) { i, s in
            Annotation("", coordinate: all[i].cl, anchor: .center) {
                SpotNumber(number: i + 1, size: size)
                    .overlay(alignment: .bottom) {
                        if times {
                            Text(race.firstArrival(at: s.metres).clock).font(.caption.weight(.semibold)).monospacedDigit().fixedSize()
                                .padding(.horizontal, 4).background(Color(.systemBackground).opacity(0.85), in: .rect(cornerRadius: 4)).offset(y: 18)
                        }
                    }
                    .offset(x: shift(i, all))
                    .highPriorityGesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
                        .onChanged { onDrag?(i, $0.location, false) }
                        .onEnded { onDrag?(i, $0.location, true) }, isEnabled: onDrag != nil)
            }
        }
    }
}

extension MapCameraUpdateContext {
    /// Metres on the ground for one point on the screen. The map camera has a view angle of 30 degrees.
    func scale(height: CGFloat) -> Double { camera.distance * 0.536 / max(1, height) }
}

/// The course and its distance marks.
struct CourseLayer: MapContent {
    let course: Course
    let unit: DistanceUnit
    var marks = true
    /// Places that must stay free, such as a spot.
    var free: [Coordinate] = []
    var scale = 0.0

    private var signs: [(metres: Double, text: String)] {
        let step = course.length > 30_000 ? 5.0 : course.length > 12_000 ? 5 : 1
        return stride(from: step, to: course.length / unit.metres - step * 0.2, by: step)
            .map { (metres: $0 * unit.metres, text: "\(Int($0)) \(unit.short)") }
            .filter { s in !free.contains { $0.distance(to: course.coordinate(at: s.metres)) < 36 * scale } }
    }

    var body: some MapContent {
        MapPolyline(coordinates: course.points.map(\.cl)).stroke(Color.runner, style: .init(lineWidth: 5, lineCap: .round, lineJoin: .round))
        if marks {
            ForEach(signs, id: \.metres) { s in
                Annotation("", coordinate: course.coordinate(at: s.metres).cl) {
                    Text(s.text).font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(.white)
                        .padding(.horizontal, 4).padding(.vertical, 1).background(Color.runner, in: .rect(cornerRadius: 4))
                }
            }
        }
    }
}

struct RouteLayer: MapContent {
    let route: Route
    var thin = false
    var faded = false

    private var parkName: String {
        guard let place = route.steps.first(where: { $0.kind == .park })?.place else { return t("Park near here", "Parkeer in de buurt") }
        return place.isEmpty ? t("Car park", "Parkeerplaats") : place
    }

    var body: some MapContent {
        MapPolyline(coordinates: route.line.map(\.cl))
            .stroke(Color.way.opacity(faded ? 0.35 : 1), style: .init(lineWidth: thin ? 4 : 6, lineCap: .round, lineJoin: .round, dash: route.isEstimate ? [4, 8] : []))
        if let p = route.parking, !faded {
            Annotation(parkName, coordinate: p.cl) {
                Image(systemName: "parkingsign").font(.caption.weight(.semibold)).foregroundStyle(.white)
                    .frame(width: 24, height: 24).background(Color.way, in: .rect(cornerRadius: 6))
            }
        }
    }
}

struct ClosureLayer: MapContent {
    let closures: [Closure]

    var body: some MapContent {
        ForEach(closures.filter { !$0.isOpen }) { c in
            ForEach(Array(c.lines.enumerated()), id: \.offset) { _, line in
                MapPolyline(coordinates: line.map(\.cl)).stroke(.red, style: .init(lineWidth: c.official == nil ? 5 : 3, lineCap: .round, lineJoin: .round))
            }
            // A city can have a hundred official closures. A sign for each one hides the map.
            if c.official == nil, let line = c.lines.first, !line.isEmpty {
                Annotation(c.name, coordinate: line[line.count / 2].cl) {
                    Image(systemName: "minus.circle.fill").font(.title3).symbolRenderingMode(.palette).foregroundStyle(.white, .red)
                }
            }
        }
    }
}

/// One large button at the bottom of a screen. It stays easy to see when it is not available.
struct MainButton: View {
    @Environment(\.isEnabled) private var isEnabled
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.headline).padding(.horizontal, 20).foregroundStyle(isEnabled ? Color.white : Color(.secondaryLabel))
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(isEnabled ? Color.way : Color(.systemGray4), in: .capsule)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
    }

    private struct PressStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.75 : 1) }
    }
}
