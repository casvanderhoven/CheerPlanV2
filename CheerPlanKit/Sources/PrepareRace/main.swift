// Makes the file of one race for the race list, or puts new closures in it.
//
//   swift run PrepareRace <race id> --out <folder> [--course <file.gpx>] [--closures <file.json> --review <file.json>]
//
// --course   A new course. The tool then downloads the streets from OpenStreetMap.
// --closures The closed streets that the first Claude task found.
// --review   What the second Claude task says about them. Only closures with the agreement of both go into the race file.
//            race-data/README.md describes both files.
//
// The exit code is 2 when the file is ready, but a person must look at a closure.
// The folder gets races/<race id>.json, and races.json has "ready": true for this race.
import CheerPlanKit
import Foundation

func stop(_ text: String) -> Never {
    FileHandle.standardError.write(Data((text + "\n").utf8))
    exit(1)
}

var values: [String: String] = [:], id = "", rest = Array(CommandLine.arguments.dropFirst())
while let a = rest.first {
    rest.removeFirst()
    if a.hasPrefix("--") {
        guard ["--out", "--course", "--closures", "--review"].contains(a), let v = rest.first else { stop("Unknown or incomplete option: \(a)") }
        values[a] = v
        rest.removeFirst()
    } else { id = a }
}
guard !id.isEmpty, let out = values["--out"].map({ URL(fileURLWithPath: $0) }) else { stop("Use: PrepareRace <race id> --out <folder> [--course <file.gpx>] [--closures <file.json> --review <file.json>]") }

do {
    let listFile = out.appendingPathComponent("races.json"), file = out.appendingPathComponent("races/\(id).json")
    var list = try (try? Data(contentsOf: listFile)).map { try RaceList(data: $0) } ?? .bundled()
    guard let i = list.races.firstIndex(where: { $0.id == id }) else { stop("The race \(id) is not in races.json. Add its name, country, date and distance first.") }

    var race: PreparedRace
    if let path = values["--course"] {
        let course = try GPXFile(data: Data(contentsOf: URL(fileURLWithPath: path))).course
        let expected = list.races[i].metres
        guard abs(course.length - expected) < max(300, expected * 0.03) else { stop("The course is \(Int(course.length)) m, but the race is \(Int(expected)) m. Is this the correct file?") }
        // A wide area, so that most supporters do not need the street service.
        let streets = try await StreetDownload.network(for: course, home: nil, reach: 3000)
        race = PreparedRace(id: id, zone: list.races[i].zone, course: course, network: streets)
        if let old = try? PreparedRace(data: Data(contentsOf: file), id: id) { (race.closures, race.checked, race.sources) = (old.closures, old.checked, old.sources) }
        print("Course: \(Int(course.length)) m. Streets: \(streets.ways.count).")
    } else { race = try PreparedRace(data: Data(contentsOf: file), id: id) }

    var report = ClosureReport()
    if let path = values["--closures"] {
        guard let other = values["--review"] else { stop("Closures need a review by the second task: --review <file.json>") }
        report = try race.use(ClosureInput(data: Data(contentsOf: URL(fileURLWithPath: path))), ClosureReview(data: Data(contentsOf: URL(fileURLWithPath: other))))
        print("Closed streets: \(race.closures.count).")
        for d in report.disputed { print("NOT IN THE FILE, no agreement: \(d.street). \(d.why)") }
        for name in report.notOnMap { print("NOT IN THE FILE, not on the street map: \(name)") }
        for name in report.kept { print("STAYS CLOSED, no page says that it is open: \(name)") }
    }

    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try race.data().write(to: file, options: .atomic)
    list.races[i].ready = true
    let e = JSONEncoder()
    e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    try e.encode(list).write(to: listFile, options: .atomic)
    print("Ready: \(file.path)")
    if !report.isClear { exit(2) }
} catch { stop("Failed: \(error)") }
