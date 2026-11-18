import SwiftUI

struct StandingsView: View {
    @Environment(\.hubContentWidth) private var contentWidth
    @Environment(\.hubTeamPalette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(TeamSession.self) private var session
    private var store: StandingsStore { session.standings }

    var body: some View {
        ZStack {
            AppColor.paleRed.ignoresSafeArea()

            Group {
                if !store.feeds.isEmpty {
                    if usesExpandedReadingLayout {
                        expandedStandingsContent
                    } else if contentWidth >= 650 {
                        tabletStandingsContent
                    } else {
                        phoneStandingsContent
                    }
                } else if store.isLoading {
                    ProgressView("Loading standings…")
                        .tint(AppColor.ink)
                        .foregroundStyle(AppColor.ink)
                } else {
                    errorView
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let error = store.errorMessage {
                Text(error).font(.caption).foregroundStyle(AppColor.inkMuted).padding(8)
            }
        }
        .navigationTitle("Standings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(AppColor.paleRed, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.light, for: .navigationBar)

        .onAppear { session.setVisible("standings", true) }
        .onDisappear { session.setVisible("standings", false) }
    }

    private var usesExpandedReadingLayout: Bool {
        dynamicTypeSize.usesExpandedReadingLayout
    }

    private var expandedStandingsContent: some View {
        VStack(spacing: 0) {
            modePicker

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if let league = store.mode.league,
                       let feed = store.feeds[league] {
                        ForEach(feed.divisions) { division in
                            expandedStandingSection(
                                title: "\(league.fullName) · \(division.name)",
                                teams: division.teams,
                                gamesBackTitle: "GB",
                                showsCutoff: false,
                                highlightsFavorite: league == store.selectedLeague
                            )
                        }
                    } else if let feed = store.feeds[store.selectedLeague] {
                        expandedStandingSection(
                            title: "\(store.selectedLeague.fullName) · Wild Card",
                            teams: feed.wildCard,
                            gamesBackTitle: "WCGB",
                            showsCutoff: true,
                            highlightsFavorite: true
                        )
                        Text("Top three teams hold the wild-card positions.")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(AppColor.ink.opacity(0.82))
                    }

                    standingsFooter
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
                .foregroundStyle(AppColor.ink)
            }
            .refreshable { await store.load() }
        }
        .padding(.top, 8)
    }

    private func expandedStandingSection(
        title: String,
        teams: [StandingsTeam],
        gamesBackTitle: String,
        showsCutoff: Bool,
        highlightsFavorite: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.title3.weight(.black))
                .foregroundStyle(AppColor.navy)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppColor.nightRaised)

            ForEach(Array(teams.enumerated()), id: \.element.id) { index, team in
                if showsCutoff && index == 3 {
                    cutoffLine(compact: false)
                        .padding(.horizontal, 16)
                }
                expandedStandingRow(
                    team,
                    gamesBackTitle: gamesBackTitle,
                    highlightsFavorite: highlightsFavorite
                )
                if index < teams.count - 1 {
                    Divider().overlay(AppColor.rule).padding(.leading, 16)
                }
            }
        }
        .cardStyle(padding: 0)
    }

    private func expandedStandingRow(
        _ team: StandingsTeam,
        gamesBackTitle: String,
        highlightsFavorite: Bool
    ) -> some View {
        let gamesBack = gamesBackTitle == "WCGB" ? team.wildCardGamesBack : team.gamesBack
        let emphasized = highlightsFavorite && team.isFavorite

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(team.rank).font(AppFont.number).foregroundStyle(AppColor.boneMuted)
                Text(team.cityName)
                    .font(.headline.weight(emphasized ? .black : .bold))
                    .foregroundStyle(emphasized ? AppColor.amber : AppColor.bone)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if team.isFavorite {
                    Image(systemName: "star.fill")
                        .foregroundStyle(AppColor.amber)
                        .accessibilityLabel("Favorite team")
                }
            }
            VStack(spacing: 5) {
                standingsMetric("Wins", "\(team.wins)", emphasized: emphasized)
                standingsMetric("Losses", "\(team.losses)", emphasized: emphasized)
                standingsMetric("Winning percentage", team.pct, emphasized: emphasized)
                standingsMetric(gamesBackTitle == "WCGB" ? "Wild-card games back" : "Games back", gamesBack, emphasized: emphasized)
                standingsMetric("Last 10", team.lastTen, emphasized: emphasized)
                standingsMetric("Streak", team.streak, emphasized: emphasized, valueColor: AppColor.streakColor(team.streak))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(emphasized ? palette.tint : Color.clear)
        .overlay(alignment: .leading) {
            if emphasized { Rectangle().fill(palette.line).frame(width: 3) }
        }
    }

    private func standingsMetric(
        _ label: String,
        _ value: String,
        emphasized: Bool,
        valueColor: Color? = nil
    ) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(AppColor.boneMuted)
                .fixedSize(horizontal: false, vertical: true)
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
            Text(value)
                .font(.body.weight(emphasized ? .bold : .regular).monospacedDigit())
                .foregroundStyle(valueColor ?? (emphasized ? AppColor.amber : AppColor.bone))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var phoneStandingsContent: some View {
        VStack(spacing: 0) {
            modePicker

            ScrollView {
                LazyVStack(spacing: 5) {
                    if let league = store.mode.league,
                       let feed = store.feeds[league] {
                        HubCardGrid(minimumWidth: 440, compactSpacing: 5) {
                            ForEach(feed.divisions) { division in
                                standingsCard(
                                    title: division.name,
                                    teams: division.teams,
                                    gamesBackTitle: "GB",
                                    showsCutoff: false,
                                    highlightsFavorite: league == store.selectedLeague
                                )
                            }
                        }
                    } else if let feed = store.feeds[store.selectedLeague] {
                        standingsCard(
                            title: "\(store.selectedLeague.shortName) Wild Card",
                            teams: feed.wildCard,
                            gamesBackTitle: "WCGB",
                            showsCutoff: true,
                            highlightsFavorite: true
                        )

                        Text("Top three teams hold the wild-card positions.")
                            .font(.system(size: contentWidth >= 650 ? 13 : 11, weight: .bold))
                            .foregroundStyle(AppColor.ink.opacity(0.82))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                    }

                    standingsFooter
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
                .foregroundStyle(AppColor.ink)
            }
            .refreshable {
                await store.load()
            }
        }
        .padding(.top, contentWidth >= 650 ? 16 : 12)
    }

    private var tabletStandingsContent: some View {
        GeometryReader { geometry in
            let rowPadding = tabletRowPadding(for: geometry.size.height)

            ScrollView {
                LazyVStack(spacing: max(8, rowPadding)) {
                    ForEach(StandingsLeague.allCases) { league in
                        if let feed = store.feeds[league] {
                            leagueSection(feed, league: league, rowPadding: rowPadding)
                        }
                    }
                    standingsFooter
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 6)
                .foregroundStyle(AppColor.ink)
            }
            .refreshable { await store.load() }
        }
    }

    private func leagueSection(
        _ feed: StandingsFeed,
        league: StandingsLeague,
        rowPadding: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(league.fullName)
                .font(.system(size: 14, weight: .black))
                .foregroundStyle(AppColor.ink)

            HStack(alignment: .top, spacing: 6) {
                VStack(spacing: 3) {
                    ForEach(feed.divisions) { division in
                        standingsCard(
                            title: division.name,
                            teams: division.teams,
                            gamesBackTitle: "GB",
                            showsCutoff: false,
                            highlightsFavorite: league == store.selectedLeague,
                            compact: true,
                            compactRowPadding: rowPadding
                        )
                    }
                }
                .frame(maxWidth: .infinity, alignment: .top)

                VStack(spacing: 3) {
                    standingsCard(
                        title: "\(league.shortName) Wild Card",
                        teams: feed.wildCard,
                        gamesBackTitle: "WCGB",
                        showsCutoff: true,
                        highlightsFavorite: league == store.selectedLeague,
                        compact: true,
                        compactRowPadding: rowPadding
                    )
                }
                .frame(maxWidth: .infinity, alignment: .top)
            }
        }
    }

    private var standingsFooter: some View {
        let updates = StandingsLeague.allCases.compactMap { store.feeds[$0]?.updatedText }
        let updated = updates.first ?? "—"
        let delayed = store.feeds.values.contains(where: \.isDelayed)
        #if HUB_NBA_PROTOTYPE
        let footer = "\(delayed ? "Data delayed · " : "")MLB Stats API"
        #else
        let footer = "\(delayed ? "Data delayed · " : "")Updated \(updated) · MLB Stats API"
        #endif
        return Text(footer)
            .font(usesExpandedReadingLayout ? .footnote : .system(size: contentWidth >= 650 ? 12 : 10, weight: .semibold))
            .foregroundStyle(AppColor.ink.opacity(0.72))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 5)
    }

    @ViewBuilder
    private var modePicker: some View {
        if usesExpandedReadingLayout {
            Picker("Standings view", selection: Bindable(store).mode) {
                ForEach(StandingsMode.allCases) { mode in Text(mode.title).tag(mode) }
            }
            .pickerStyle(.menu)
            .font(.body)
            .frame(minHeight: 44)
            .padding(.horizontal, 12)
        } else {
            compactModePicker
        }
    }

    private var compactModePicker: some View {
        HStack(spacing: 0) {
            ForEach(StandingsMode.allCases) { mode in
                Button {
                    store.mode = mode
                } label: {
                    Text(mode.title)
                        .font(
                            .system(
                                size: store.mode == mode ? 16 : 13,
                                weight: store.mode == mode ? .black : .semibold
                            )
                        )
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .foregroundStyle(store.mode == mode ? AppColor.ink : AppColor.inkMuted)
                        .overlay(alignment: .bottom) {
                            if store.mode == mode {
                                Rectangle().fill(AppColor.accent).frame(height: 2)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func standingsCard(
        title: String,
        teams: [StandingsTeam],
        gamesBackTitle: String,
        showsCutoff: Bool,
        highlightsFavorite: Bool,
        compact: Bool = false,
        compactRowPadding: CGFloat = 4
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            standingsHeader(title: title, gamesBackTitle: gamesBackTitle, compact: compact)

            ForEach(Array(teams.enumerated()), id: \.element.id) { index, team in
                if showsCutoff && index == 3 {
                    cutoffLine(compact: compact)
                }
                standingsRow(
                    team,
                    gamesBackTitle: gamesBackTitle,
                    highlightsFavorite: highlightsFavorite,
                    compact: compact,
                    compactRowPadding: compactRowPadding
                )
            }
        }
        .cardStyle(padding: compact ? 6 : 10)
    }

    private func standingsHeader(title: String, gamesBackTitle: String, compact: Bool) -> some View {
        let widths = columnWidths(compact: compact, gamesBackTitle: gamesBackTitle)
        return HStack(spacing: 0) {
            Text(title)
                .font(.system(size: compact ? 12 : (contentWidth >= 650 ? 18 : 16), weight: .black))
                .foregroundStyle(AppColor.navy)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("W").frame(width: widths.wins)
            Text("L").frame(width: widths.losses)
            Text("PCT").frame(width: widths.pct)
            Text(gamesBackTitle).frame(width: widths.gamesBack)
            Text("L10").frame(width: widths.lastTen)
            Text("STRK").frame(width: widths.streak)
        }
        .font(.system(size: compact ? 11 : (contentWidth >= 650 ? 13 : 11), weight: .black))
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .foregroundStyle(AppColor.hunterGreen)
        .padding(.horizontal, compact ? 2 : 5)
        .padding(.bottom, compact ? 0 : 2)
    }

    private func standingsRow(
        _ team: StandingsTeam,
        gamesBackTitle: String,
        highlightsFavorite: Bool,
        compact: Bool,
        compactRowPadding: CGFloat
    ) -> some View {
        let gamesBack = gamesBackTitle == "WCGB" ? team.wildCardGamesBack : team.gamesBack
        let emphasized = highlightsFavorite && team.isFavorite
        let widths = columnWidths(compact: compact, gamesBackTitle: gamesBackTitle)
        return HStack(spacing: 0) {
            HStack(spacing: compact ? 2 : 5) {
                Text(team.rank)
                    .font(AppFont.number)
                    .foregroundStyle(AppColor.boneMuted)
                    .lineLimit(1)
                    .frame(minWidth: 26)
                Text(team.cityName)
                    .font(AppFont.body)
                    .foregroundStyle(emphasized ? AppColor.amber : AppColor.bone)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            tableValue("\(team.wins)", width: widths.wins, emphasized: emphasized, compact: compact)
            tableValue("\(team.losses)", width: widths.losses, emphasized: emphasized, compact: compact)
            tableValue(team.pct, width: widths.pct, emphasized: emphasized, compact: compact)
            tableValue(
                gamesBack,
                width: widths.gamesBack,
                emphasized: emphasized,
                compact: compact,
                color: gamesBack == "—" ? AppColor.boneMuted : gamesBack == "0" || gamesBack == "0.0" ? AppColor.bone : AppColor.steel
            )
            tableValue(team.lastTen, width: widths.lastTen, emphasized: emphasized, compact: compact)
            Text(team.streak)
                .font(AppFont.number)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(AppColor.streakColor(team.streak))
                .frame(width: widths.streak)
        }
        .font(AppFont.number)
        .foregroundStyle(AppColor.bone)
        .padding(.horizontal, compact ? 2 : 5)
        .padding(.vertical, compact ? compactRowPadding : (contentWidth >= 650 ? 13 : 7))
        .background(emphasized ? palette.tint : Color.clear)
        .overlay(alignment: .leading) {
            if emphasized {
                Rectangle().fill(palette.line).frame(width: 3)
            }
        }
        .clipShape(Rectangle())
    }

    private func tableValue(
        _ value: String,
        width: CGFloat,
        emphasized: Bool = false,
        compact: Bool = false,
        color: Color? = nil
    ) -> some View {
        Text(value)
            .font(AppFont.number)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .foregroundStyle(color ?? AppColor.bone)
            .frame(width: width)
    }

    private func tabletRowPadding(for availableHeight: CGFloat) -> CGFloat {
        min(5, max(1.5, (availableHeight - 800) / 90))
    }

    private func columnWidths(compact: Bool, gamesBackTitle: String) -> (
        wins: CGFloat,
        losses: CGFloat,
        pct: CGFloat,
        gamesBack: CGFloat,
        lastTen: CGFloat,
        streak: CGFloat
    ) {
        if compact {
            return (28, 28, 48, gamesBackTitle == "WCGB" ? 55 : 48, 44, 43)
        }
        return (28, 28, 46, gamesBackTitle == "WCGB" ? 48 : 38, 42, 38)
    }

    private func cutoffLine(compact: Bool) -> some View {
        HStack(spacing: 8) {
            Rectangle().fill(AppColor.teamAccent.opacity(0.55)).frame(height: 1)
            Text("Playoff cut")
                .font(.system(size: compact ? 8 : (contentWidth >= 650 ? 13 : 11), weight: .black))
                .foregroundStyle(AppColor.red)
            Rectangle().fill(AppColor.teamAccent.opacity(0.55)).frame(height: 1)
        }
        .padding(.vertical, compact ? 0 : 1)
    }

    private var errorView: some View {
        ContentUnavailableView {
            Label("Standings Unavailable", systemImage: "wifi.exclamationmark")
        } description: {
            Text(store.errorMessage ?? "The standings could not be loaded.")
        } actions: {
            Button("Try Again") {
                Task { await store.load() }
            }
            .buttonStyle(HubProminentButtonStyle())
            .tint(AppColor.red)
        }
    }
}

#Preview {
    NavigationStack {
        StandingsView()
    }

    .environment(TeamSession(team: .boston))
    .environment(AppModel())
}
