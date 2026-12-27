import Accessibility
import CheerPlanKit
import MapKit
import SwiftUI

/// Race day: the map, what to do now, and one main button.
struct RaceDayView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(SettingKey.unit) private var unit = DistanceUnit.kilometres
    @AppStorage(SettingKey.voice) private var voice = true
    @State private var model: RaceDayModel
    @State private var camera = MapCameraPosition.automatic
    @State private var follows = true
    @State private var scale = 5.0
    @State private var showSteps = false
    @State private var changeStart = false
    @State private var actualStart = Date()

    init(race: Race, practice: Bool, store: RaceStore) {
        _model = State(initialValue: RaceDayModel(race: race, practice: practice, store: store))
    }

    private var race: Race { model.race }

    var body: some View {
        NavigationStack {
            Group {
                if model.session.phase == .finished { results } else { live }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") {
                        model.stop()
                        dismiss()
                    }
                }
                if model.session.canUndo { ToolbarItem(placement: .topBarTrailing) { Button("Undo") { Task { await model.undo() } } } }
                // Many supporters hear about a late start after they left.
                if model.session.phase != .leave, model.session.phase != .finished {
                    ToolbarItem(placement: .topBarTrailing) { Menu("More", systemImage: "ellipsis") { Button("The race started late", systemImage: "clock") { askStart() } } }
                }
            }
        }
        .task {
            await model.begin(voice: voice)
            aim()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                await model.tick()
                if model.session.phase == .travel, follows, scenePhase == .active { aim() }
            }
        }
        .onChange(of: model.session.phase) { _, _ in
            follows = true
            aim()
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            model.stop()
        }
        .sheet(isPresented: $showSteps) { steps }
        .sheet(isPresented: $changeStart) { startSheet }
        .task(id: model.message) {
            guard let text = model.message else { return }
            AccessibilityNotification.Announcement(text).post()
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled { model.clearMessage() }
        }
    }

    private var title: String {
        if model.session.phase == .finished { return "Results" }
        return "Spot \(model.session.index + 1) of \(race.spots.count)"
    }

    private func askStart() {
        actualStart = max(model.session.actualStart, min(model.now, model.session.actualStart.addingTimeInterval(3600)))
        changeStart = true
    }

    private var pass: String { race.runners.count == 1 ? "passes" : "pass" }

    private var place: String { model.spot.map { Words.place($0.metres, of: race.course, unit: unit) } ?? "" }

    // MARK: Map

    private var live: some View {
        VStack(spacing: 0) {
            if model.isPractice { practiceBar }
            if model.session.phase == .travel { instruction }
            map
            panel.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Color(.systemBackground))
        }
    }

    private var map: some View {
        Map(position: $camera) {
            CourseLayer(course: race.course, unit: unit, free: model.spot.map { [race.course.coordinate(at: $0.metres)] } ?? [], scale: scale)
            ClosureLayer(closures: race.closures)
            if let route = model.route ?? model.leg?.route { RouteLayer(route: route) }
            if let s = model.spot {
                Annotation("", coordinate: race.course.coordinate(at: s.metres).cl) { SpotNumber(number: model.session.index + 1, size: 36) }
            }
            if model.isPractice, let p = model.position, model.session.phase == .travel {
                Annotation("", coordinate: p.cl) {
                    Circle().fill(Color.way).frame(width: 20, height: 20).overlay(Circle().strokeBorder(.white, lineWidth: 3)).shadow(radius: 2)
                }
            } else { UserAnnotation() }
        }
        .mapControls { MapCompass() }
        .onMapCameraChange { scale = $0.scale(height: 440) }
        .overlay(alignment: .top) { banner }
        .simultaneousGesture(DragGesture().onChanged { _ in follows = false })
        .overlay(alignment: .bottomTrailing) {
            if !follows {
                Button("Centre the map", systemImage: "location.fill") {
                    follows = true
                    aim()
                }
                .labelStyle(.iconOnly).font(.title3).frame(width: 48, height: 48).background(.regularMaterial, in: .circle).padding(12)
            }
        }
    }

    /// A message that does not stop the directions. It goes away without a tap.
    @ViewBuilder private var banner: some View {
        if let text = model.message {
            HStack(spacing: 12) {
                Text(text).font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, alignment: .leading)
                if model.canOpenRoad {
                    Button("Road is open") { Task { await model.roadIsOpen() } }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8).background(.regularMaterial, in: .rect(cornerRadius: 12)).padding(12)
        }
    }

    private func aim() {
        withAnimation(.easeOut(duration: 0.4)) {
            if model.session.phase == .travel, let route = model.route, let p = model.position ?? route.line.first {
                let ahead = route.bearing(at: model.progress)
                camera = .camera(MapCamera(centerCoordinate: p.cl, distance: model.stepDistance < 150 ? 600 : 1100, heading: ahead, pitch: 0))
            } else if let s = model.spot {
                let here = race.course.coordinate(at: s.metres)
                if model.session.phase == .wait {
                    camera = .region(.init(center: here.cl, latitudinalMeters: 700, longitudinalMeters: 700))
                } else { camera = .region(MapFrame.region((model.leg?.route?.line ?? []) + [here], room: 1.5)) }
            }
        }
    }

    // MARK: Directions

    private var instruction: some View {
        Button { showSteps = true } label: {
            HStack(spacing: 16) {
                if model.isThere {
                    Image(systemName: "mappin.and.ellipse").font(.largeTitle).frame(width: 48)
                    Text("You are at the spot").font(.title2.weight(.semibold))
                } else if let s = model.step {
                    Image(systemName: s.symbol).font(.largeTitle.weight(.semibold)).frame(width: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Words.distance(model.stepDistance, unit: unit)).font(.title.weight(.semibold)).monospacedDigit()
                        Text(s.sentence).font(.headline).fontWeight(.medium).lineLimit(2)
                    }
                } else if model.hasNoRoute {
                    Image(systemName: "map").font(.largeTitle).frame(width: 48)
                    Text("No open route found. Use the map").font(.headline)
                } else { ProgressView().tint(.white) }
                Spacer(minLength: 0)
                Image(systemName: "list.bullet").font(.title3)
            }
            .foregroundStyle(.white).padding(16).frame(maxWidth: .infinity, minHeight: 88)
            // The bar must not go behind the title, because the title is dark.
            .background(Color(red: 0.08, green: 0.08, blue: 0.09), ignoresSafeAreaEdges: [])
        }
        .buttonStyle(.plain).accessibilityHint("Shows all directions").accessibilityIdentifier("instruction")
    }

    private var steps: some View {
        NavigationStack {
            List { if let r = model.route { StepList(route: r, unit: unit) } }
                .navigationTitle("Directions").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSteps = false } } }
        }
    }

    // MARK: What to do now

    @ViewBuilder private var panel: some View {
        switch model.session.phase {
        case .leave, .missed: leavePanel
        case .travel: travelPanel
        case .wait: waitPanel
        case .finished: EmptyView()
        }
    }

    private func fact(_ label: String, _ value: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(color)
            Text(label).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var leavePanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                if model.session.phase == .missed { Text("You missed \(race.runnerNames)").font(.subheadline).foregroundStyle(.secondary) }
                Text(headline).font(.title.weight(.semibold)).monospacedDigit()
                if let leg = model.leg, !leg.leaveIsKnown {
                    Text("\(race.runnerNames) should be there at \(leg.firstRunner.clock). There is no open route from your start place.")
                } else if let leg = model.leg {
                    Text("\(leg.spot.mode.label) \(Words.minutes(leg.travelSeconds)) min to \(place). \(race.runnerNames) should be there at \(leg.firstRunner.clock).")
                }
            }
            MainButton(title: "Start directions") { Task { await model.leave() } }
            if model.leg?.status == .impossible {
                Button("Skip this spot") { Task { await model.skip() } }.frame(maxWidth: .infinity, minHeight: 44)
            }
            if model.session.phase == .leave {
                Button("The race started late") { askStart() }.frame(maxWidth: .infinity, minHeight: 44)
            }
        }
    }

    /// The answer to "can I still be there?" comes before the time to leave.
    private var headline: String {
        guard let leg = model.leg else { return "" }
        if !leg.leaveIsKnown { return "No route to \(place)" }
        if leg.status == .impossible { return "\(Words.span(Words.minutes(-leg.spareSeconds))) too late for \(place)" }
        return wait(until: leg.leaveBy)
    }

    /// A supporter can open race day before the day of the race.
    private func isToday(_ date: Date) -> Bool { Calendar.current.isDate(date, inSameDayAs: model.now) }

    private func wait(until date: Date?) -> String {
        guard let date else { return "" }
        let s = date.timeIntervalSince(model.now)
        if s <= 0 { return "Leave now" }
        if !isToday(date) { return "Leave on \(date.shortDay), \(date.clock)" }
        return s < 3600 ? "Leave in \(max(1, Words.minutes(from: model.now, to: date))) min" : "Leave at \(date.clock)"
    }

    private var travelPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let c = model.crossingAhead, !model.isThere {
                Label("Cross the course in \(Words.distance(max(0, c.at - model.progress), unit: unit)). Wait for a gap between the runners", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.medium)).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.yellow.opacity(0.3), in: .rect(cornerRadius: 10))
            }
            if model.location.denied && !model.isPractice {
                Text("Location is off. Allow it in the Settings app to follow the directions").font(.subheadline)
            }
            HStack {
                fact("You arrive", model.arrival.clock)
                fact("\(race.runnerNames) \(pass)", model.leg.map { isToday($0.firstRunner) ? $0.firstRunner.clock : $0.firstRunner.shortDay } ?? "")
                fact(model.spareSeconds < 0 ? "Too late" : "Spare", Words.span(abs(Words.minutes(from: model.arrival, to: model.leg?.firstRunner ?? model.now))), color: model.spareSeconds < 0 ? .red : .primary)
            }
            MainButton(title: "I am at the spot") { Task { await model.arrive() } }
            HStack(spacing: 12) {
                Button("Road is closed", systemImage: "minus.circle") { Task { await model.roadIsClosed() } }.frame(maxWidth: .infinity, minHeight: 44)
                if model.spareSeconds < 0 { Button("Skip this spot") { Task { await model.skip() } }.frame(maxWidth: .infinity, minHeight: 44) }
            }
        }
    }

    private var waitPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                if model.isOverdue {
                    Text("\(expected) \(race.expected.count == 1 ? "is" : "are") later than expected").font(.title.weight(.semibold))
                    if let next = model.nextLeg {
                        Text(next.status == .impossible ? "You are now too late for the next spot, so you can also stay here."
                             : next.leaveBy > model.now ? "You can wait until \(next.leaveBy.clock) and still reach the next spot." : "Leave now to reach the next spot.")
                    } else { Text("This is your last spot, so you can stay.") }
                } else if let s = model.spot {
                    let w = race.window(at: s.metres)
                    let first = race.expected.map { race.arrival(of: $0, at: s.metres) }.min() ?? model.now
                    Text(first.timeIntervalSince(model.now) > 60 ? "Look for \(expected) in \(Words.span(Words.minutes(from: model.now, to: first)))" : "Look for \(expected) now").font(.title.weight(.semibold)).monospacedDigit()
                    Text("Between \(w.lowerBound.clock) and \(w.upperBound.clock), \(model.runnersComeFrom).")
                }
            }
            // Each runner has their own button, because they do not run together. The first expected runner is on top.
            ForEach(race.expected.sorted { race.arrival(of: $0, at: model.spot?.metres ?? 0) < race.arrival(of: $1, at: model.spot?.metres ?? 0) }) { r in
                MainButton(title: "I saw \(r.name)") { Task { await model.saw(r) } }
            }
            Button(race.spots.count > model.session.index + 1 ? "I missed \(expected), go to the next spot" : "I missed \(expected)") { Task { await model.skip() } }
                .frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    private var expected: String { Race.names(race.expected) }

    private var practiceBar: some View {
        HStack {
            Text("Practice, \(model.now.clock)").font(.subheadline.weight(.medium)).monospacedDigit()
            Spacer()
            Button("Skip ahead", systemImage: "forward.fill") { Task { await model.skipAhead(); if follows { aim() } } }.font(.subheadline.weight(.medium))
        }
        .padding(.horizontal, 16).frame(height: 44).background(Color(.secondarySystemBackground))
    }

    private var startSheet: some View {
        NavigationStack {
            Form {
                DatePicker("The race started at", selection: $actualStart, displayedComponents: .hourAndMinute)
                Section { Text("CheerPlan corrects all times of the day.").foregroundStyle(.secondary) }
            }
            .navigationTitle("Start time").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { changeStart = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        changeStart = false
                        Task { await model.startWas(actualStart) }
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: Results

    private var results: some View {
        List {
            Section {
                ForEach(race.runners) { r in
                    let seen = model.session.sightings(of: r.id).count
                    Text("You saw \(r.name) \(seen) \(seen == 1 ? "time" : "times")").font(.title.weight(.semibold)).padding(.vertical, 8)
                }
            }
            Section {
                ForEach(Array(model.session.results.enumerated()), id: \.offset) { i, r in
                    HStack(spacing: 12) {
                        SpotNumber(number: i + 1, result: r.seenAt == nil ? .missed : .seen)
                        Text(Words.mark(r.metres, of: race.course, unit: unit))
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            ForEach(race.runners) { p in
                                Text((race.runners.count > 1 ? p.name + " " : "") + (r.time(of: p.id)?.clock ?? "missed")).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            MainButton(title: "Done") {
                if !model.isPractice { model.finish() }
                dismiss()
            }
            .padding(16).background(.bar)
        }
    }
}
