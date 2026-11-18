import SwiftUI

struct PitchingView: View {
    @Environment(\.hubContentWidth) private var contentWidth
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(TeamSession.self) private var session
    private var store: PitchingStore { session.pitching }
    let team: HubTeam
    let onSelectPlayer: (Int) -> Void

    init(team: HubTeam, onSelectPlayer: @escaping (Int) -> Void = { _ in }) {
        self.team = team
        self.onSelectPlayer = onSelectPlayer
    }

    private var usesExpandedReadingLayout: Bool {
        dynamicTypeSize.usesExpandedReadingLayout
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                AppColor.paleRed.ignoresSafeArea()

                Group {
                    if let feed = store.feed {
                        pitchingContent(feed, chartHeight: contentWidth >= 650 ? max(380, geometry.size.height * 0.55) : 270)
                    } else if store.isLoading {
                        ProgressView("Loading pitching…")
                            .tint(AppColor.ink)
                            .foregroundStyle(AppColor.ink)
                    } else {
                        errorView
                    }
                }
            }
        }
        .navigationTitle("Pitching")
        .navigationBarTitleDisplayMode(.inline)

        .onAppear { session.setVisible("pitching", true) }
        .onDisappear { session.setVisible("pitching", false) }
    }

    private func pitchingContent(_ feed: PitchingFeed, chartHeight: CGFloat) -> some View {
        ScrollView {
            // Keep the small page shell eager; only the pitcher records need lazy
            // layout. Nesting lazy groups can make enlarged records jump on scroll.
            VStack(spacing: 14) {
                rolePicker

                impactCard(chartHeight: chartHeight)

                let sortLayout = usesExpandedReadingLayout ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .center))
                sortLayout {
                    Text(store.filter.reportsTitle)
                        .font(AppFont.displaySmall)
                        .foregroundStyle(AppColor.ink)

                    Spacer()

                    Picker("Report order", selection: Bindable(store).sort) {
                        ForEach(PitcherSort.allCases) { sort in
                            Text(sort.title).tag(sort)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(AppColor.ink)
                }

                if usesExpandedReadingLayout {
                    LazyVStack(spacing: 14) {
                        ForEach(Array(store.visiblePitchers.enumerated()), id: \.element.id) { index, pitcher in
                            expandedPitcherCard(pitcher, rank: index + 1)
                        }
                    }
                } else {
                    HubCardGrid {
                        ForEach(Array(store.visiblePitchers.enumerated()), id: \.element.id) { index, pitcher in
                            pitcherCard(pitcher, rank: index + 1)
                        }
                    }
                }

                sourcesNote(feed)
            }
            .padding(16)
            .foregroundStyle(AppColor.ink)
        }
        .refreshable {
            await store.load()
        }
    }

    private func expandedPitcherCard(_ pitcher: PitcherReport, rank: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(store.sort.title.uppercased()) RANK \(rank)")
                .font(.caption.weight(.black))
                .foregroundStyle(AppColor.red)
            if team.supportsPlayers {
                Button { onSelectPlayer(pitcher.id) } label: {
                    HStack(spacing: 5) {
                        Text(pitcher.name)
                        Image(systemName: "person.crop.circle")
                    }
                    .font(.headline)
                    .foregroundStyle(AppColor.navy)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Open player biography")
            } else {
                Text(pitcher.name).font(.headline).foregroundStyle(AppColor.navy)
            }
            Text("\(pitcher.handedness) · \(pitcher.role) · \(pitcher.games) G\(pitcher.starts > 0 ? " · \(pitcher.starts) GS" : "")")
                .font(.subheadline)
            Text("\(pitcher.warGap.signedText) fWAR")
                .font(AppFont.numberLarge)
                .foregroundStyle(pitcher.warGap >= 0 ? AppColor.green : AppColor.red)
            Text(pitcher.story)
                .font(.body)
                .lineSpacing(2)
            comparisonTable(pitcher)
        }
        .cardStyle()
    }

    @ViewBuilder
    private var rolePicker: some View {
        if usesExpandedReadingLayout {
            Picker("Pitcher role", selection: Bindable(store).filter) {
                ForEach(PitcherFilter.allCases) { filter in Text(filter.title).tag(filter) }
            }
            .pickerStyle(.menu)
            .font(.body)
            .frame(minHeight: 44)
        } else {
            compactRolePicker
        }
    }

    private var compactRolePicker: some View {
        HStack(spacing: 0) {
            ForEach(PitcherFilter.allCases) { filter in
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        store.filter = filter
                    }
                } label: {
                    Text(filter.title)
                        .font(
                            .system(
                                size: store.filter == filter ? 16 : 13,
                                weight: store.filter == filter ? .black : .semibold
                            )
                        )
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .foregroundStyle(store.filter == filter ? AppColor.ink : AppColor.inkMuted)
                        .overlay(alignment: .bottom) {
                            if store.filter == filter {
                                Rectangle().fill(AppColor.accent).frame(height: 2)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(store.filter == filter ? .isSelected : [])
            }
        }
    }

    private func impactCard(chartHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Label("Above forecast", systemImage: "circle.fill")
                    .foregroundStyle(AppColor.green)
                Label("Below forecast", systemImage: "circle.fill")
                    .foregroundStyle(AppColor.red)
            }
            .font(.system(size: 12, weight: .black))
            .frame(maxWidth: .infinity, alignment: .center)

            PitchingImpactChart(pitchers: store.visiblePitchers)
                .frame(height: chartHeight)

            if usesExpandedReadingLayout {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Chart values")
                        .font(.subheadline.weight(.bold))
                    ForEach(store.visiblePitchers) { pitcher in
                        Text("\(pitcher.name): actual \(pitcher.actual.war.twoPlaces) fWAR; forecast \(pitcher.forecastToDate.war.twoPlaces)")
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .cardStyle()
    }

    private func pitcherCard(_ pitcher: PitcherReport, rank: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            let layout = usesExpandedReadingLayout ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .top))
            layout {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(store.sort.title.uppercased()) RANK \(rank)")
                        .font(.caption2.weight(.black))
                        .foregroundStyle(AppColor.red)
                    if team.supportsPlayers {
                        Button {
                            onSelectPlayer(pitcher.id)
                        } label: {
                            HStack(spacing: 5) {
                                Text(pitcher.name)
                                Image(systemName: "person.crop.circle")
                                    .font(.caption)
                            }
                            .font(.headline)
                            .foregroundStyle(AppColor.navy)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Open player biography")
                    } else {
                        Text(pitcher.name)
                        .font(.headline)
                        .foregroundStyle(AppColor.navy)
                    }
                    Text("\(pitcher.handedness) · \(pitcher.role) · \(pitcher.games) G\(pitcher.starts > 0 ? " · \(pitcher.starts) GS" : "")")
                        .font(.caption)
                        .foregroundStyle(AppColor.ink)
                }

                Spacer()

                Text("\(pitcher.warGap.signedText) fWAR")
                    .font(AppFont.numberLarge)
                    .foregroundStyle(pitcher.warGap >= 0 ? AppColor.green : AppColor.red)
            }

            Text(pitcher.story)
                .font(.subheadline)
                .lineSpacing(2)

            forecastTrack(actual: pitcher.actual.war, forecast: pitcher.forecastToDate.war)

            comparisonTable(pitcher)
        }
        .cardStyle()
    }

    private func forecastTrack(actual: Double, forecast: Double) -> some View {
        GeometryReader { geometry in
            let maximum = max(actual, forecast, 0.35) * 1.12
            ZStack(alignment: .leading) {
                Rectangle().fill(AppColor.rule)
                Rectangle()
                    .fill(actual >= forecast ? AppColor.positive : AppColor.accent)
                    .frame(width: geometry.size.width * max(actual, 0) / maximum)
                Rectangle()
                    .fill(AppColor.inkMuted)
                    .frame(width: 2, height: 15)
                    .offset(x: geometry.size.width * max(forecast, 0) / maximum)
            }
        }
        .frame(height: 10)
        .clipShape(Rectangle())
    }

    @ViewBuilder
    private func comparisonTable(_ pitcher: PitcherReport) -> some View {
        if usesExpandedReadingLayout {
            VStack(alignment: .leading, spacing: 14) {
                comparisonRows(pitcher)
            }
        } else {
            Grid(horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow { Text(""); Text("ACTUAL"); Text("FORECAST") }
                    .font(.caption2.weight(.black))
                    .foregroundStyle(AppColor.ink)
                comparisonRows(pitcher)
            }
            .font(.caption.monospacedDigit())
        }
    }

    @ViewBuilder
    private func comparisonRows(_ pitcher: PitcherReport) -> some View {
        comparisonRow("fWAR", pitcher.actual.war.twoPlaces, pitcher.forecastToDate.war.twoPlaces)
        comparisonRow("Innings", pitcher.actual.ip, pitcher.forecastToDate.ip.onePlace)
        comparisonRow("ERA", pitcher.actual.era.twoPlaces, pitcher.forecast?.era.twoPlaces ?? "—")
        comparisonRow("FIP", pitcher.actual.fip.twoPlaces, pitcher.forecast?.fip.twoPlaces ?? "—")
        comparisonRow("K−BB%", "\(pitcher.actual.kMinusBbPct.onePlace)%", pitcher.forecast.map { "\($0.kMinusBbPct.onePlace)%" } ?? "—")
    }

    @ViewBuilder
    private func comparisonRow(_ label: String, _ actual: String, _ forecast: String) -> some View {
        if usesExpandedReadingLayout {
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(.headline)
                Text("Actual: \(actual)").font(.body.monospacedDigit())
                Text("Forecast: \(forecast)").font(.body.monospacedDigit())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        } else {
            GridRow {
                Text(label).fontWeight(.bold).frame(maxWidth: .infinity, alignment: .leading)
                Text(actual)
                Text(forecast).foregroundStyle(AppColor.ink)
            }
        }
    }

    private func sourcesNote(_ feed: PitchingFeed) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Forecast by now prorates each pitcher’s preseason Steamer projection to \(team.cityName)’s games played. Actual value is FanGraphs fWAR.")
            #if HUB_NBA_PROTOTYPE
            Text("FanGraphs + MLB")
            #else
            Text("Updated \(feed.updatedText) · FanGraphs + MLB")
            #endif
        }
        .font(.caption)
        .foregroundStyle(AppColor.ink.opacity(0.82))
        .padding(.vertical, 8)
    }

    private var errorView: some View {
        ContentUnavailableView {
            Label("Pitching Unavailable", systemImage: "wifi.exclamationmark")
        } description: {
            Text(store.errorMessage ?? "The pitching outlook could not be loaded.")
        } actions: {
            Button("Try Again") {
                Task { await store.load() }
            }
            .buttonStyle(HubProminentButtonStyle())
            .tint(AppColor.red)
        }
    }
}

private struct PitchingImpactChart: View {
    @Environment(\.hubContentWidth) private var contentWidth
    let pitchers: [PitcherReport]

    var body: some View {
        Canvas { context, size in
            let plot = CGRect(x: 40, y: 12, width: max(size.width - 50, 1), height: max(size.height - 42, 1))
            let minimum = -0.2
            let xMaximum = max(1, pitchers.map(\.forecastToDate.war).max() ?? 1) * 1.1
            let yMaximum = max(1, pitchers.map(\.actual.war).max() ?? 1) * 1.1

            func x(_ value: Double) -> CGFloat {
                plot.minX + CGFloat((value - minimum) / (xMaximum - minimum)) * plot.width
            }
            func y(_ value: Double) -> CGFloat {
                plot.maxY - CGFloat((value - minimum) / (yMaximum - minimum)) * plot.height
            }

            for tick in 0...Int(ceil(max(xMaximum, yMaximum))) {
                let value = Double(tick)
                if value <= yMaximum {
                    var horizontal = Path()
                    horizontal.move(to: CGPoint(x: plot.minX, y: y(value)))
                    horizontal.addLine(to: CGPoint(x: plot.maxX, y: y(value)))
                    context.stroke(horizontal, with: .color(AppColor.separator), lineWidth: 0.8)
                    context.draw(
                        Text("\(tick)").font(.system(size: 8)).foregroundStyle(AppColor.ink),
                        at: CGPoint(x: plot.minX - 7, y: y(value)),
                        anchor: .trailing
                    )
                }
            }

            var parity = Path()
            parity.move(to: CGPoint(x: x(minimum), y: y(minimum)))
            let parityMax = min(xMaximum, yMaximum)
            parity.addLine(to: CGPoint(x: x(parityMax), y: y(parityMax)))
            context.stroke(
                parity,
                with: .color(AppColor.inkMuted),
                style: StrokeStyle(lineWidth: 1.2, dash: [5, 5])
            )

            let labels = Set(
                pitchers.sorted {
                    ($0.actual.war + abs($0.warGap)) > ($1.actual.war + abs($1.warGap))
                }.prefix(contentWidth >= 650 ? 10 : 8).map(\.id)
            )

            let dotFrames = pitchers.map { pitcher in
                let radius = min(10, 3.5 + sqrt(pitcher.actual.ipValue) * 0.42)
                return CGRect(x: x(pitcher.forecastToDate.war) - radius - 2,
                              y: y(pitcher.actual.war) - radius - 2,
                              width: radius * 2 + 4, height: radius * 2 + 4)
            }
            var occupiedLabelFrames: [CGRect] = []
            let maximumGap = max(pitchers.map { abs($0.warGap) }.max() ?? 0, 0.25)
            for pitcher in pitchers.sorted(by: { $0.actual.ipValue > $1.actual.ipValue }) {
                let point = CGPoint(x: x(pitcher.forecastToDate.war), y: y(pitcher.actual.war))
                let radius = min(10, 3.5 + sqrt(pitcher.actual.ipValue) * 0.42)
                let gapStrength = min(abs(pitcher.warGap) / maximumGap, 1)
                let pointColor = performanceColor(gap: pitcher.warGap, strength: gapStrength)
                let pointPath = Path(
                    ellipseIn: CGRect(
                        x: point.x - radius,
                        y: point.y - radius,
                        width: radius * 2,
                        height: radius * 2
                    )
                )
                context.fill(pointPath, with: .color(pointColor))
                context.stroke(
                    pointPath,
                    with: .color(
                        (pitcher.warGap >= 0 ? AppColor.positive : AppColor.accent).opacity(0.7)
                    ),
                    lineWidth: 0.8
                )

                if labels.contains(pitcher.id) {
                    let label = pitcher.name.split(separator: " ").last.map(String.init) ?? pitcher.name
                    let estimatedWidth = max(30, CGFloat(label.count) * 6.2)
                    var placement: (frame: CGRect, drawsLeft: Bool)?
                    for drawsLeft in [false, true] {
                        for offset: CGFloat in [0, -10, 10] {
                            let frame = CGRect(
                                x: drawsLeft ? point.x - radius - 5 - estimatedWidth : point.x + radius + 5,
                                y: point.y + offset - 6,
                                width: estimatedWidth, height: 12
                            )
                            guard plot.contains(frame),
                                  !dotFrames.contains(where: { $0.intersects(frame) }),
                                  !occupiedLabelFrames.contains(where: { $0.intersects(frame.insetBy(dx: -3, dy: -2)) }) else { continue }
                            placement = (frame, drawsLeft)
                            break
                        }
                        if placement != nil { break }
                    }
                    guard let placement else { continue }
                    occupiedLabelFrames.append(placement.frame)
                    let drawsLeft = placement.drawsLeft
                    let labelX = drawsLeft ? placement.frame.maxX : placement.frame.minX
                    let labelY = placement.frame.midY
                    context.draw(
                        Text(label)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(AppColor.navy),
                        at: CGPoint(x: labelX, y: labelY),
                        anchor: drawsLeft ? .trailing : .leading
                    )
                }
            }

            context.drawLayer { axisContext in
                axisContext.translateBy(x: 9, y: plot.midY)
                axisContext.rotate(by: .degrees(-90))
                axisContext.draw(
                    Text("ACTUAL fWAR")
                        .font(.system(size: 10, weight: .black))
                        .foregroundStyle(AppColor.navy),
                    at: .zero,
                    anchor: .center
                )
            }

            context.draw(
                Text("FORECAST BY NOW")
                    .font(.system(size: 10, weight: .black))
                    .foregroundStyle(AppColor.navy),
                at: CGPoint(x: plot.midX, y: size.height - 3),
                anchor: .bottom
            )
        }
        .accessibilityLabel("Actual pitching fWAR compared with forecast fWAR")
    }
}

private func performanceColor(gap: Double, strength: Double) -> Color {
    let amount = min(max(strength, 0), 1)
    let light: (red: Double, green: Double, blue: Double)
    let dark: (red: Double, green: Double, blue: Double)

    if gap >= 0 {
        light = (0.76, 0.89, 0.80)
        dark = (0.05, 0.29, 0.17)
    } else {
        light = (0.96, 0.79, 0.80)
        dark = (0.56, 0.06, 0.11)
    }

    return Color(
        red: light.red + (dark.red - light.red) * amount,
        green: light.green + (dark.green - light.green) * amount,
        blue: light.blue + (dark.blue - light.blue) * amount
    )
}

private extension Double {
    var signedText: String {
        let value = onePlace
        return self >= 0 ? "+\(value)" : value
    }

    var onePlace: String {
        formatted(.number.precision(.fractionLength(1)))
    }

    var twoPlaces: String {
        formatted(.number.precision(.fractionLength(2)))
    }
}

#Preview {
    NavigationStack {
        PitchingView(team: .boston)
    }

    .environment(TeamSession(team: .boston))
    .environment(AppModel())
}
