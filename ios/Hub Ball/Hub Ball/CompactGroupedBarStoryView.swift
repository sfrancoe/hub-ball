import SwiftUI

/// Scoped native presentation. Existing trajectory and screening stories retain their views.
struct CompactGroupedBarStoryView: View {
    let story: TrajectoryStory
    let presentation: TrajectoryStory.CompactBars
    var onCompleted: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .headline) private var numberSize: CGFloat = 22
    @State private var playback = TrajectoryPlayback()
    @State private var launched = false
    @State private var finished = false
    @State private var details = false
    @State private var hold = StoryCompletionHold()
    @State private var delivered = false
    private let ink = Color(hubHex: "#0B1B2B")
    private let colors = [Color(hubHex: "#2374CB"), Color(hubHex: "#D54343")]
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var reduced: Bool {
        #if DEBUG
        reduceMotion || ProcessInfo.processInfo.environment["HUB_STORY_REDUCE_MOTION"] == "1"
        #else
        reduceMotion
        #endif
    }
    private var previewTime: Double? {
        #if DEBUG
        ProcessInfo.processInfo.environment["HUB_STORY_PREVIEW_TIME"].flatMap(Double.init)
        #else
        nil
        #endif
    }
    var body: some View {
        GeometryReader { window in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text(story.title).font(.system(.title2, design: .serif).bold())
                        .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("compact.title")
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 20) { legend }
                        VStack(alignment: .leading, spacing: 8) { legend }
                    }
                    TimelineView(.animation(paused: finished || reduced || scenePhase != .active || previewTime != nil || details)) { _ in
                        let elapsed = previewTime ?? playback.time(now: now, duration: story.chart.durationSeconds)
                        let growth = TrajectoryStory.CompactBars.growth(elapsed: elapsed, duration: story.chart.durationSeconds, reducedMotion: reduced)
                        let plotHeight: CGFloat = typeSize.isAccessibilitySize ? 180 : min(250, max(160, window.size.height * 0.36))
                        if typeSize.isAccessibilitySize {
                            VStack(spacing: 28) {
                                ForEach(Array(presentation.categories.enumerated()), id: \.offset) { index, category in group(index, category, growth, plotHeight) }
                            }
                        } else {
                            HStack(alignment: .bottom, spacing: 24) {
                                ForEach(Array(presentation.categories.enumerated()), id: \.offset) { index, category in group(index, category, growth, plotHeight) }
                            }
                        }
                    }.accessibilityElement(children: .contain).accessibilityIdentifier("compact.plot")
                    Text(presentation.caveat).font(.caption).foregroundStyle(ink.opacity(0.65))
                        .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("compact.caveat")
                    HStack {
                        Button(action: replay) { Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 44) }
                            .accessibilityLabel("Replay the two-second chart").accessibilityIdentifier("compact.replay")
                        Spacer()
                        Button { details = true } label: { Image(systemName: "info.circle").frame(width: 44, height: 44) }
                            .accessibilityLabel("At-bat counts, dates and sources").accessibilityIdentifier("compact.details")
                    }.tint(ink.opacity(0.7))
                }.padding(24).frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity)
            }
        }
        .background(Color(hubHex: "#F5F2EA").ignoresSafeArea()).foregroundStyle(ink)
        .sheet(isPresented: $details) { detailSheet }
        .onAppear { if !launched { playback.start(now: now, reducedMotion: reduced, duration: story.chart.durationSeconds); launched = true } }
        .onDisappear { playback.pause(now: now, duration: story.chart.durationSeconds); hold.pause() }
        .onChange(of: details) { _, value in
            if value { playback.pause(now: now, duration: story.chart.durationSeconds); hold.pause() }
            else if scenePhase == .active { playback.resume(now: now, duration: story.chart.durationSeconds) }
        }
        .onChange(of: scenePhase) { _, value in
            if value == .active && !details { playback.resume(now: now, duration: story.chart.durationSeconds) }
            else { playback.pause(now: now, duration: story.chart.durationSeconds); hold.pause() }
        }
        .background {
            PlaybackClock(active: launched && scenePhase == .active && !details && previewTime == nil && !delivered) { clock in
                let complete = playback.time(now: clock, duration: story.chart.durationSeconds) >= story.chart.durationSeconds
                if complete && !finished { playback.pause(now: clock, duration: story.chart.durationSeconds); finished = true }
                if let onCompleted, hold.tick(now: clock, complete: complete, duration: typeSize.isAccessibilitySize || voiceOver ? 15 : 6) { delivered = true; onCompleted() }
            }
        }
    }
    @ViewBuilder private var legend: some View {
        ForEach(0..<2, id: \.self) { index in
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 2).fill(colors[index]).frame(width: 14, height: 5).accessibilityHidden(true)
                Text(story.chart.series[index].label).font(.caption.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            }.accessibilityLabel((index == 0 ? "Blue: " : "Red: ") + story.chart.series[index].label)
        }
    }
    private func group(_ index: Int, _ category: TrajectoryStory.CompactBars.Category, _ growth: Double, _ plotHeight: CGFloat) -> some View {
        VStack(spacing: 12) {
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(0..<2, id: \.self) { seriesIndex in
                    let value = story.chart.series[seriesIndex].points[index].y
                    let sample = seriesIndex == 0 ? category.before : category.after
                    VStack(spacing: 6) {
                        Text(TrajectoryStory.CompactBars.averageLabel(value)).font(.system(size: numberSize, weight: .semibold, design: .rounded)).monospacedDigit()
                            .minimumScaleFactor(0.8).lineLimit(1).opacity(growth >= 0.999 ? 1 : 0)
                            .accessibilityIdentifier("compact.value.\(index).\(seriesIndex)")
                        Rectangle().fill(colors[seriesIndex]).frame(height: max(0, plotHeight * value / story.chart.yAxis.maximum * growth))
                            .accessibilityIdentifier("compact.bar.\(index).\(seriesIndex)")
                    }.frame(maxWidth: .infinity).frame(height: plotHeight + numberSize * 1.25 + 6, alignment: .bottom)
                        .foregroundStyle(colors[seriesIndex]).accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(category.label). \(story.chart.series[seriesIndex].label). \(TrajectoryStory.CompactBars.averageLabel(value)) batting average; \(sample.hits) hits in \(sample.atBats) at-bats.")
                        .accessibilityIdentifier("compact.sample.\(index).\(seriesIndex)")
                }
            }.overlay(alignment: .bottom) { Rectangle().fill(ink.opacity(0.2)).frame(height: 1).accessibilityHidden(true) }
            Text(category.label).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.center).accessibilityIdentifier("compact.category.\(index)")
        }.frame(maxWidth: .infinity).accessibilityElement(children: .contain).accessibilityIdentifier("compact.group.\(index)")
    }
    private var detailSheet: some View {
        NavigationStack {
            List {
                ForEach(Array(presentation.categories.enumerated()), id: \.offset) { index, category in
                    Section(category.label) {
                        ForEach(0..<2, id: \.self) { seriesIndex in
                            let sample = seriesIndex == 0 ? category.before : category.after
                            Text("\(story.chart.series[seriesIndex].label): \(sample.hits)/\(sample.atBats) · \(TrajectoryStory.CompactBars.averageLabel(story.chart.series[seriesIndex].points[index].y))")
                        }
                    }
                }
                Section("Dates & counting") { ForEach(story.methodology, id: \.self) { Text($0) } }
                Section("Sources") { ForEach(story.sources) { source in if let url = StoryContract.sourceURL(source.url) { Link(source.title, destination: url) } } }
            }.navigationTitle("Chart details").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { details = false }.accessibilityIdentifier("compact.details.close") } }
        }
    }
    private func replay() { hold.reset(); delivered = false; finished = false; playback.start(now: now, reducedMotion: reduced, duration: story.chart.durationSeconds) }
}
