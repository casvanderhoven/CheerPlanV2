import ActivityKit
import SwiftUI
import WidgetKit

@main
struct CheerPlanWidgets: WidgetBundle {
    var body: some Widget { RaceDayLiveActivity() }
}

struct RaceDayLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RaceDayActivity.self) { context in
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(context.state.title).font(.headline)
                    Text(context.state.detail).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(context.state.label).font(.caption).foregroundStyle(.secondary)
                    Text(context.state.date, style: .time).font(.title2.weight(.semibold)).monospacedDigit()
                }
            }
            .padding(16)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(context.state.title).font(.headline).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing) {
                        Text(context.state.label).font(.caption).foregroundStyle(.secondary)
                        Text(context.state.date, style: .time).font(.title3.weight(.semibold)).monospacedDigit()
                    }
                    .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.detail).font(.subheadline).foregroundStyle(.secondary)
                }
            } compactLeading: {
                Image(systemName: "figure.run")
            } compactTrailing: {
                Text(context.state.date, style: .time).monospacedDigit().font(.caption2)
            } minimal: {
                Image(systemName: "figure.run")
            }
        }
    }
}
