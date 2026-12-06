#if canImport(ActivityKit)
import ActivityKit
import SwiftUI
import WidgetKit

struct HubBallLiveGameActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: HubBallGameAttributes.self) { context in
            // Lock Screen / Notification Center Banner
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.attributes.sport)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white.opacity(0.6))
                    HStack(spacing: 8) {
                        Text(context.attributes.awayAbbr).font(.headline.weight(.black))
                        Text("\(context.state.awayScore)").font(.title2.weight(.bold).monospacedDigit())
                    }
                    .foregroundStyle(.white)
                }

                Spacer()

                VStack(spacing: 3) {
                    HStack(spacing: 4) {
                        if !context.state.isFinal {
                            Circle().fill(Color(red: 0.29, green: 0.87, blue: 0.50)).frame(width: 6, height: 6)
                        }
                        Text(context.state.statusText)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(context.state.isFinal ? .white.opacity(0.7) : Color(red: 0.29, green: 0.87, blue: 0.50))
                    }
                    if !context.attributes.broadcast.isEmpty {
                        Text(context.attributes.broadcast)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text("HUB BALL")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color(red: 0.23, green: 0.62, blue: 1.0))
                    HStack(spacing: 8) {
                        Text("\(context.state.homeScore)").font(.title2.weight(.bold).monospacedDigit())
                        Text(context.attributes.homeAbbr).font(.headline.weight(.black))
                    }
                    .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .activityBackgroundTint(Color(red: 0.06, green: 0.08, blue: 0.12))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.attributes.awayAbbr).font(.caption.weight(.bold)).foregroundStyle(.secondary)
                        Text("\(context.state.awayScore)").font(.title2.weight(.bold).monospacedDigit())
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(context.attributes.homeAbbr).font(.caption.weight(.bold)).foregroundStyle(.secondary)
                        Text("\(context.state.homeScore)").font(.title2.weight(.bold).monospacedDigit())
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 2) {
                        Text(context.state.statusText)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(context.state.isFinal ? .secondary : Color(red: 0.29, green: 0.87, blue: 0.50))
                        if !context.attributes.broadcast.isEmpty {
                            Text(context.attributes.broadcast).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text("Hub Ball · \(context.attributes.sport)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            } compactLeading: {
                Text("\(context.attributes.awayAbbr) \(context.state.awayScore)")
                    .font(.caption2.weight(.bold).monospacedDigit())
            } compactTrailing: {
                Text("\(context.attributes.homeAbbr) \(context.state.homeScore)")
                    .font(.caption2.weight(.bold).monospacedDigit())
            } minimal: {
                Text("\(context.state.awayScore)–\(context.state.homeScore)")
                    .font(.caption2.weight(.bold).monospacedDigit())
            }
        }
    }
}
#endif
