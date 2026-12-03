import SwiftUI
import WidgetKit

@main
struct WeShouldGoWidgetsBundle: WidgetBundle {
    var body: some Widget {
        CountdownWidget()
        TodayPlanWidget()
        PackingWidget()
        TravelStatsWidget()
        #if os(iOS)
        DriveLiveActivityWidget()
        #endif
    }
}
