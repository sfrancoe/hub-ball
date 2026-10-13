import SwiftUI

private enum AtBatStyle {
    static let background = Color(hubHex: "#0B1628"), hit = Color(hubHex: "#63BCFF")
    static let hitless = Color(hubHex: "#50617B"), empty = Color(hubHex: "#17273C")
}

struct GroupedAtBatStoryView: View {
    let story: GroupedAtBatStory
    var onCompleted: (() -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var playback = TrajectoryPlayback()
    @State private var launched = false
    @State private var delivered = false
    @State private var hold = StoryCompletionHold()
    @State private var sourcesPresented = false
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
        if let raw = ProcessInfo.processInfo.environment["HUB_STORY_PREVIEW_TIME"], let value = Double(raw), value.isFinite, (0...story.durationSeconds).contains(value) { return value }
        #endif
        return nil
    }
    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(story.title).font(.largeTitle.weight(.heavy)).fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader).accessibilityIdentifier("grouped-grid.title")
                    Text(story.deck).font(.title3).fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(Color(hubHex: "#C6D4E9")).accessibilityIdentifier("grouped-grid.deck")
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 18) { legend }
                        VStack(alignment: .leading, spacing: 8) { legend }
                    }.font(.subheadline).accessibilityIdentifier("grouped-grid.legend")
                    HStack {
                        Text("EACH SQUARE = 1 AT-BAT WITH RUNNERS IN SCORING POSITION").font(.caption.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 12)
                        Button { replay() } label: { Label("Replay", systemImage: "play.fill").fixedSize(horizontal: true, vertical: false) }
                            .frame(minHeight: 44).accessibilityIdentifier("grouped-grid.replay")
                    }.foregroundStyle(Color(hubHex: "#FFC52F"))
                    TimelineView(.animation(paused: reduced || scenePhase != .active || sourcesPresented || delivered || previewTime != nil || playback.elapsed >= story.durationSeconds)) { _ in
                        let time = previewTime ?? playback.time(now: now, duration: story.durationSeconds)
                        VStack(alignment: .leading, spacing: 16) {
                            if typeSize.isAccessibilitySize {
                                AccessibleAtBatPlot(story: story, time: time)
                            } else {
                                AtBatPlot(story: story, time: time)
                                    .aspectRatio(CGSize(width: 620, height: GroupedAtBatStory.Layout(groups: story.groups).height), contentMode: .fit)
                            }
                            Text(story.payoffVisible(at: time) ? story.payoff : "Watch the story unfold…")
                                .font(.title2.weight(.bold)).fixedSize(horizontal: false, vertical: true)
                                .foregroundStyle(story.payoffVisible(at: time) ? .white : .white.opacity(0.65))
                                .accessibilityIdentifier("grouped-grid.payoff").id("grouped-grid.final")
                        }
                    }
                    Text(story.caveat).font(.footnote).fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(.white.opacity(0.75)).accessibilityIdentifier("grouped-grid.caveat")
                }.padding(18).frame(maxWidth: 820, alignment: .leading).frame(maxWidth: .infinity)
            }
            .onChange(of: playback.elapsed >= story.durationSeconds) { _, complete in
                if complete && onCompleted != nil { withAnimation(reduced ? nil : .easeOut(duration: 0.25)) { scroll.scrollTo("grouped-grid.final", anchor: .bottom) } }
            }
        }.background(AtBatStyle.background.ignoresSafeArea()).foregroundStyle(.white).tint(.white)
            .navigationTitle("").navigationBarTitleDisplayMode(.inline).preferredColorScheme(.dark)
            .toolbarBackground(AtBatStyle.background, for: .navigationBar).toolbarBackground(.visible, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Button { sourcesPresented = true } label: { Image(systemName: "info.circle").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("Data and sources").accessibilityIdentifier("grouped-grid.sources")
            } }
            .sheet(isPresented: $sourcesPresented) {
                NavigationStack {
                    List {
                        Section("Exact counts") {
                            ForEach(story.groups) { group in
                                Text("\(group.label): \(group.hits) hits, \(group.hitlessAtBats) hitless at-bats, \(group.atBats) at-bats total.")
                            }
                            Text("Team total: \(story.totalHits) hits in \(story.totalAtBats) at-bats.")
                        }
                        Section("How we count") { ForEach(story.methodology, id: \.self) { Text($0) } }
                        Section("Original sources") {
                            ForEach(story.sources) { source in
                                if let url = StoryContract.sourceURL(source.url) { Link(source.title, destination: url) }
                            }
                        }
                    }.navigationTitle("Data and sources")
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { sourcesPresented = false }.accessibilityIdentifier("grouped-grid.sources.close") } }
                }
            }
            .onAppear { if !launched { replay(); launched = true } else { playback.resume(now: now, duration: story.durationSeconds) } }
            .onDisappear { playback.pause(now: now, duration: story.durationSeconds); hold.pause() }
            .onChange(of: scenePhase) { _, phase in
                hold.pause()
                if phase == .active && !sourcesPresented { playback.resume(now: now, duration: story.durationSeconds) }
                else { playback.pause(now: now, duration: story.durationSeconds) }
            }
            .onChange(of: sourcesPresented) { _, shown in
                hold.pause()
                if shown { playback.pause(now: now, duration: story.durationSeconds) }
                else if scenePhase == .active { playback.resume(now: now, duration: story.durationSeconds) }
            }
            .onChange(of: reduced) { _, value in if value { replay() } }
            .background {
                PlaybackClock(active: launched && !delivered && scenePhase == .active && !sourcesPresented && previewTime == nil && (playback.elapsed < story.durationSeconds || onCompleted != nil)) { clock in
                    let complete = playback.time(now: clock, duration: story.durationSeconds) >= story.durationSeconds
                    if complete && playback.elapsed < story.durationSeconds { playback.pause(now: clock, duration: story.durationSeconds) }
                    if let onCompleted, hold.tick(now: clock, complete: complete, duration: typeSize.isAccessibilitySize || voiceOver ? 15 : 6) {
                        delivered = true; onCompleted()
                    }
                }
            }
    }
    @ViewBuilder private var legend: some View {
        Label { Text("Hit").fixedSize() } icon: { Circle().fill(AtBatStyle.hit).frame(width: 12, height: 12) }
        Label { Text("Hitless at-bat").fixedSize() } icon: { Circle().fill(AtBatStyle.hitless).frame(width: 12, height: 12) }
    }
    private func replay() { hold.reset(); delivered = false; playback.start(now: now, reducedMotion: reduced, duration: story.durationSeconds) }
}

private struct AtBatTile: View {
    let group: GroupedAtBatStory.Group
    let index: Int
    let visible: Bool
    let side: CGFloat
    private var hit: Bool { index < group.hits }
    var body: some View {
        RoundedRectangle(cornerRadius: side * 8 / 57)
            .fill(visible ? (hit ? AtBatStyle.hit : AtBatStyle.hitless) : AtBatStyle.empty)
            .overlay { RoundedRectangle(cornerRadius: side * 8 / 57).stroke(Color(hubHex: visible ? (hit ? "#B7E3FF" : "#8193AC") : "#52637B"), lineWidth: side / 57) }
            .overlay { Text(visible ? (hit ? "H" : "—") : "").font(.system(size: side * 28 / 57, weight: .heavy)).foregroundStyle(Color(hubHex: hit ? "#091322" : "#D7E1F1")) }
            .frame(width: side, height: side).accessibilityElement(children: .ignore)
            .accessibilityLabel("\(group.label), grouped tile \(index + 1) of \(group.atBats): \(visible ? (hit ? "hit" : "hitless at-bat") : "not revealed")")
            .accessibilityIdentifier("grouped-grid.tile.\(group.id).\(index)")
    }
}

private struct AtBatPlot: View {
    let story: GroupedAtBatStory
    let time: Double
    var body: some View {
        GeometryReader { frame in
            let scale = frame.size.width / 620, layout = GroupedAtBatStory.Layout(groups: story.groups)
            ZStack(alignment: .topLeading) {
                ForEach(Array(story.groups.enumerated()), id: \.element.id) { index, group in
                    let top = layout.tops[index], count = group.revealed(at: time)
                    Text(group.label.uppercased()).font(.system(size: 29 * scale, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.55)
                        .frame(width: 350 * scale, height: 36 * scale, alignment: .leading).offset(x: 28 * scale, y: (top + 4) * scale)
                        .accessibilityAddTraits(.isHeader).accessibilityIdentifier("grouped-grid.group.\(group.id)")
                    Text("\(group.atBats) AT-BATS").font(.system(size: 24 * scale, weight: .semibold))
                        .frame(width: 210 * scale, height: 30 * scale, alignment: .trailing).offset(x: 380 * scale, y: (top + 9) * scale)
                        .accessibilityIdentifier("grouped-grid.denominator.\(group.id)")
                    Text(count == group.atBats ? "\(group.hits) HITS" : "").font(.system(size: 27 * scale, weight: .heavy))
                        .foregroundStyle(group.hits > 0 ? AtBatStyle.hit : Color(hubHex: "#A8B8CE"))
                        .frame(width: 210 * scale, height: 34 * scale, alignment: .trailing).offset(x: 380 * scale, y: (top + 44) * scale)
                        .accessibilityIdentifier("grouped-grid.hits.\(group.id)")
                    ForEach(0..<group.atBats, id: \.self) { tile in
                        AtBatTile(group: group, index: tile, visible: tile < count, side: 57 * scale)
                            .offset(x: layout.tileX(index: tile) * scale, y: layout.tileY(group: index, index: tile) * scale)
                    }
                }
                Text(story.payoffVisible(at: time) ? story.finalCaption : story.groupedCaption)
                    .font(.system(size: 21 * scale, weight: .semibold)).frame(width: 600 * scale, height: 30 * scale)
                    .offset(x: 10 * scale, y: (layout.captionY - 21) * scale).accessibilityIdentifier("grouped-grid.caption")
            }.frame(width: frame.size.width, height: layout.height * scale, alignment: .topLeading)
                .accessibilityElement(children: .contain).accessibilityHint("Grouped at-bats, not chronological game events")
        }.accessibilityIdentifier("grouped-grid.plot")
    }
}

private struct AccessibleAtBatPlot: View {
    let story: GroupedAtBatStory
    let time: Double
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 57
    @ScaledMetric(relativeTo: .body) private var gap: CGFloat = 13
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            ForEach(story.groups) { group in
                VStack(alignment: .leading, spacing: 12) {
                    Text(group.label.uppercased()).font(.headline).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    Text("\(group.atBats) AT-BATS").font(.title3.weight(.bold)).accessibilityIdentifier("grouped-grid.denominator.\(group.id)")
                    let revealed = group.revealed(at: time)
                    if revealed == group.atBats { Text("\(group.hits) hits · \(group.hitlessAtBats) hitless at-bats").font(.headline).fixedSize(horizontal: false, vertical: true) }
                    ScrollView(.horizontal) {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(side), spacing: gap), count: 8), alignment: .leading, spacing: gap) {
                            ForEach(0..<group.atBats, id: \.self) { tile in AtBatTile(group: group, index: tile, visible: tile < revealed, side: side) }
                        }.frame(width: 8 * side + 7 * gap, alignment: .leading)
                    }.accessibilityIdentifier("grouped-grid.scroll.\(group.id)")
                }
            }
            Text(story.payoffVisible(at: time) ? story.finalCaption : story.groupedCaption).font(.caption).fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .contain)
            .accessibilityHint("Grouped at-bats, not chronological game events").accessibilityIdentifier("grouped-grid.plot")
    }
}
