import SwiftUI

@main
struct CheerPlanApp: App {
    @State private var store = RaceStore()

    var body: some Scene {
        WindowGroup { RacesView().environment(store) }
    }
}
