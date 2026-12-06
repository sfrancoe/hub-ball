import SwiftUI
import WidgetKit

@main
struct HubBallWidgetBundle: WidgetBundle {
    var body: some Widget {
        MyTeamsScoreboardWidget()
        #if canImport(ActivityKit)
        HubBallLiveGameActivityWidget()
        #endif
    }
}
