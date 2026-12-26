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
    var done = false

    var body: some View {
        ZStack {
            Circle().fill(Color.primary)
            if done { Image(systemName: "checkmark").font(.system(size: size * 0.42, weight: .semibold)) } else {
                Text("\(number)").font(.system(size: size * 0.5, weight: .semibold)).monospacedDigit()
            }
        }
        .foregroundStyle(Color(.systemBackground))
        .frame(width: size, height: size)
        .overlay(Circle().strokeBorder(Color(.systemBackground), lineWidth: 2))
        .accessibilityElement()
        .accessibilityLabel("Spot \(number)")
    }
}

/// The course and its distance marks.
struct CourseLayer: MapContent {
    let course: Course
    let unit: DistanceUnit
    var marks = true

    private var signs: [(metres: Double, text: String)] {
        let step = course.length > 30_000 ? 5.0 : course.length > 12_000 ? 5 : 1
        return stride(from: step, to: course.length / unit.metres - step * 0.2, by: step).map { ($0 * unit.metres, "\(Int($0))") }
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
    var faint = false

    var body: some MapContent {
        MapPolyline(coordinates: route.line.map(\.cl))
            .stroke(Color.accentColor.opacity(faint ? 0.45 : 1), style: .init(lineWidth: faint ? 4 : 6, lineCap: .round, lineJoin: .round, dash: route.isEstimate ? [4, 8] : []))
        if let p = route.parking {
            Annotation("Park", coordinate: p.cl) {
                Image(systemName: "parkingsign").font(.caption.weight(.semibold)).foregroundStyle(.white)
                    .frame(width: 24, height: 24).background(Color.accentColor, in: .rect(cornerRadius: 6))
            }
        }
    }
}

struct ClosureLayer: MapContent {
    let closures: [Closure]

    var body: some MapContent {
        ForEach(closures) { c in
            ForEach(Array(c.lines.enumerated()), id: \.offset) { _, line in
                MapPolyline(coordinates: line.map(\.cl)).stroke(.red, style: .init(lineWidth: 5, lineCap: .butt, dash: [6, 5]))
            }
            if let line = c.lines.first, !line.isEmpty {
                Annotation(c.name, coordinate: line[line.count / 2].cl) {
                    Image(systemName: "minus.circle.fill").font(.title3).symbolRenderingMode(.palette).foregroundStyle(.white, .red)
                }
            }
        }
    }
}

/// One large button at the bottom of a screen.
struct MainButton: View {
    let title: String
    var tint: Color = .accentColor
    let action: () -> Void

    var body: some View {
        Button(action: action) { Text(title).font(.headline).frame(maxWidth: .infinity, minHeight: 36) }
            .buttonStyle(.borderedProminent).controlSize(.large).tint(tint)
    }
}
