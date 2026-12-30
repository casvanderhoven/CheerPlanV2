import MapKit
import XCTest

/// Temporary: finds out how Apple Maps answers for an arrival time. See the log of the test.
final class TransitProbe: XCTestCase {
    func testTransitTimes() async {
        let trips: [(String, (Double, Double), (Double, Double))] = [
            ("Amsterdam", (52.3791, 4.8994), (52.3389, 4.8730)),
            ("London", (51.5308, -0.1238), (51.5055, -0.0196)),
            ("New York", (40.7527, -73.9772), (40.6892, -73.9820)),
            ("Tokyo", (35.6812, 139.7671), (35.6896, 139.7006)),
            ("Liege", (50.6243, 5.5665), (50.6607, 5.6228))
        ]
        let morning = Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: Date().addingTimeInterval(86_400))!
        var lines: [String] = []
        for (name, a, b) in trips {
            for (label, day) in [("leave tomorrow", morning), ("arrive tomorrow", morning), ("arrive in 13 days", morning.addingTimeInterval(12 * 86_400))] as [(String, Date)] {
                let r = MKDirections.Request()
                r.source = MKMapItem(placemark: .init(coordinate: .init(latitude: a.0, longitude: a.1)))
                r.destination = MKMapItem(placemark: .init(coordinate: .init(latitude: b.0, longitude: b.1)))
                r.transportType = .transit
                if label.hasPrefix("arrive") { r.arrivalDate = day } else { r.departureDate = day }
                do {
                    let e = try await MKDirections(request: r).calculateETA()
                    lines.append("\(name), \(label): \(Int(e.expectedTravelTime / 60)) min, type \(e.transportType.rawValue), leaves \(e.expectedDepartureDate), arrives \(e.expectedArrivalDate)")
                } catch { lines.append("\(name), \(label): ERROR \((error as NSError).domain) \((error as NSError).code) \(error.localizedDescription)") }
            }
        }
        for l in lines { print("TRANSIT-PROBE \(l)") }
        let note = XCTAttachment(string: lines.joined(separator: "\n"))
        note.name = "transit"
        note.lifetime = .keepAlways
        add(note)
    }
}
