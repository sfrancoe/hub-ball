import SwiftUI

struct LabPadStats: View {
    let session: NBASession
    let width: CGFloat
    let openPlayer: (LabPlayerSelection) -> Void
    @State private var sportScope = 0
    @State private var basketballPool = BasketballPool.team
    private enum BasketballPool: CaseIterable {
        case team, roster, conference, league

        var scope: Int {
            switch self {
            case .team, .roster: 0
            case .conference: 1
            case .league: 2
            }
        }
    }
    private var basketball: Bool { session.sport == .nba }
    private var scope: Int { basketball ? basketballPool.scope : sportScope }
    @State private var selection: LabStatsGroup?
    @State private var search = ""
    @State private var sort = ""
    @State private var ascending = false
    private var subscriptions: HubBallSubscriptionStore { .shared }
    private var palette: LabPadPalette { LabPadPalette() }
    private var group: LabStatsGroup {
        if basketball { return basketballPool == .roster ? .allPlayers : .offense }
        return selection ?? (session.sport == .mlb ? .batting : .offense)
    }
    private var groupPicker: Binding<LabStatsGroup> {
        Binding(get: { group }, set: { selection = $0 })
    }
    private var columns: [LabLeaderColumn] {
        guard basketball else { return group.columns(for: session.sport) }
        let available = session.sport.tableLeaderColumns(.offense)
        let order = ["pointsPerGame", "fieldGoalPct", LabSport.nbaThreesKey, "threePointPct", "freeThrowPct",
                     "reboundsPerGame", "avgOffensiveRebounds", "avgDefensiveRebounds", "assistsPerGame",
                     "avgTurnovers", "stealsPerGame", "blocksPerGame", "avgFouls"]
        let playingTime = session.usesNBABDL ? LabSport.nbaPlayingTimeColumns : []
        return playingTime + order.compactMap { key in available.first { $0.id == key } }
    }
    private var sortKey: String { sort.isEmpty ? group.initialSort(for: session.sport) : sort }
    private var section: NBASection<NBALeaders> { scope == 0 ? session.teamLeaders : scope == 1 ? session.conferenceLeaders : session.leagueLeaders }
    private var rows: [LabLeaderRow] {
        let source = group == .allPlayers
            ? LabLeaderTable.allPlayerRows(section.value, roster: session.rosterEntries, columns: columns, sort: sortKey, ascending: ascending)
            : LabLeaderTable.rows(section.value, columns: columns, sort: sortKey, ascending: ascending, limit: search.isEmpty && scope != 0 ? 20 : nil)
        return source.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Player statistics")
                    .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                if let season = section.value?.season {
                    Text(season).font(.subheadline).foregroundStyle(palette.secondary)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    filters.fixedSize()
                    Spacer(minLength: 8)
                    searchField.frame(idealWidth: 220, maxWidth: 270)
                }
                VStack(alignment: .leading, spacing: 8) {
                    filters
                    searchField
                }
            }
            if !HubBallSubscriptionPolicy.canAccessStatsScope(scope, isPro: subscriptions.isPro) {
                HubBallProGateView(
                    icon: "chart.bar.xaxis",
                    title: "League-Wide & Conference Stats",
                    subtitle: "Team stats and rosters are included free. Upgrade to Hub Ball Pro to unlock full conference and league player leaderboards.",
                    highlights: [
                        "Sortable conference & league-wide leaderboards",
                        "All 124 teams across MLB, NHL, NBA & NFL",
                        "Curated News, live Bluesky Social & NFL Fantasy"
                    ],
                    secondaryActionTitle: "Back to \(session.team.name) Stats",
                    secondaryAction: {
                        if basketball { basketballPool = .team }
                        else { sportScope = 0 }
                    }
                )
            } else {
            LabPadSectionStatus(section: section)
            if group == .allPlayers { LabRosterStatus(session: session) }
            if group == .allPlayers ? session.rosterAvailable : section.value != nil {
                let players = rows
                if players.isEmpty {
                    if search.isEmpty { ContentUnavailableView("No players available", systemImage: "person.2") }
                    else { ContentUnavailableView.search(text: search) }
                } else {
                    LabPadStatTable(rows: players, columns: columns, width: width, sort: sortKey, ascending: ascending,
                                    sport: session.sport, prefix: "leaders",
                                    onSort: changeSort, openPlayer: openPlayer, showsTeams: scope != 0, showsJerseys: group == .allPlayers)
                }
            }
            Text(notes).font(.footnote).foregroundStyle(palette.secondary)
            }
        }
        .onAppear { updateVisibility() }
        .onDisappear {
            session.setRosterVisible(false)
        }
        .onChange(of: group) { _, newGroup in
            sort = ""
            ascending = newGroup == .allPlayers
            if newGroup == .allPlayers && !basketball { sportScope = 0 }
            updateVisibility()
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("lab.pad.stats")
    }
    private func updateVisibility() {
        session.setRosterVisible(group == .allPlayers)
    }
    private func poolLabel(_ pool: BasketballPool) -> String {
        switch pool {
        case .team: "Team leaders"
        case .roster: "Current roster"
        case .conference: session.team.conference == "East" ? "Eastern Conference" : "Western Conference"
        case .league: "Entire NBA"
        }
    }

    @ViewBuilder private var filters: some View {
        if basketball {
            Menu {
                Picker("Players", selection: $basketballPool) {
                    ForEach(BasketballPool.allCases, id: \.self) { pool in
                        Text(poolLabel(pool)).tag(pool)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(poolLabel(basketballPool))
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
                .font(.subheadline.weight(.semibold))
                .padding(.vertical, 3)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Player pool, " + poolLabel(basketballPool))
            .accessibilityIdentifier("lab.pad.stats.pool")
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { sportFilters }
                VStack(alignment: .leading, spacing: 4) { sportFilters }
            }
        }
    }

    @ViewBuilder private var sportFilters: some View {
        categories.pickerStyle(.menu)
        if group != .allPlayers { scopePicker }
    }

    private var categories: some View {
        Picker("Stat group", selection: groupPicker) {
            ForEach(LabStatsGroup.groups(for: session.sport), id: \.self) { option in
                Text(option.title(for: session.sport)).tag(option)
            }
        }.accessibilityIdentifier("lab.pad.stats.group")
    }
    private var scopePicker: some View {
        Picker("Statistics scope", selection: $sportScope) {
            Text("Team").tag(0); Text(session.team.conference).tag(1); Text(session.sport.rawValue).tag(2)
        }.pickerStyle(.menu)
            .accessibilityIdentifier("lab.pad.stats.scope")
    }
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(palette.secondary).accessibilityHidden(true)
            TextField("Find a player", text: $search).textFieldStyle(.plain)
                .accessibilityIdentifier("lab.pad.stats.search")
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(palette.secondary).accessibilityLabel("Clear search")
            }
        }
        .font(.subheadline).padding(.horizontal, 12).frame(minHeight: 44)
        .background(palette.raised, in: RoundedRectangle(cornerRadius: 10))
    }
    private func changeSort(_ key: String) {
        if sortKey == key { ascending.toggle() } else { sort = key; ascending = ["name", "jersey"].contains(key) }
    }
    private var notes: String {
        let context: String
        switch session.sport {
        case .nba: context = (session.usesNBABDL ? "GP is games played. Other counting stats are per-game averages." : "Per-game averages. 3PM is a season total; shooting columns are percentages.") + " No minimum-games or attempts qualification."
        case .mlb: context = "Reported regular-season totals. IP counts innings and outs. Rate columns have no minimum-attempts qualification."
        case .nfl: context = "Regular-season totals, including all teams played for. Team labels follow current provider assignments."
        case .nhl: context = "Season totals across all teams. Rate sorts have no minimum-games qualification."
        }
        return context + " A dash means unavailable." + (scope == 0 || !search.isEmpty ? "" : " Showing the first 20 in the selected sort order.")
    }
}

/// Both tablet tables use the existing typed rows and sorting. The pinned identity
/// column and a single horizontal scroller keep all sport-specific values aligned.
struct LabPadStatTable: View {
    let rows: [LabLeaderRow]
    let columns: [LabLeaderColumn]
    let width: CGFloat
    let sort: String
    let ascending: Bool
    let sport: LabSport
    let prefix: String
    let onSort: (String) -> Void
    let openPlayer: (LabPlayerSelection) -> Void
    var showsTeams = false
    var showsJerseys = false
    var isHomePreview = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var scaledRowHeight: CGFloat = 48
    @ScaledMetric(relativeTo: .body) private var scaledStatWidth: CGFloat = 82
    @ScaledMetric(relativeTo: .caption) private var scaledHeadingHeight: CGFloat = 44
    private var palette: LabPadPalette { LabPadPalette() }
    private var expanded: Bool { typeSize.usesExpandedReadingLayout }
    private var compactHome: Bool { isHomePreview && !expanded }
    private var narrowHome: Bool { compactHome && width < 870 }
    private var rowHeight: CGFloat {
        if expanded { return scaledRowHeight }
        return scaledRowHeight * (compactHome ? 28 : 36) / 48
    }
    private var statWidth: CGFloat {
        if expanded { return scaledStatWidth }
        let minimum: CGFloat = narrowHome || (!isHomePreview && sport == .nba) ? 40 : compactHome ? 44 : 52
        return scaledStatWidth * minimum / 82
    }
    private var headingHeight: CGFloat {
        if expanded { return scaledHeadingHeight }
        return scaledHeadingHeight * (compactHome ? 24 : 33) / 44
    }
    private var nameWidth: CGFloat {
        if expanded { return min(max(150, width * 0.5), 460) }
        if !isHomePreview && sport == .nba {
            return min(176, max(146, width - statWidth * CGFloat(columns.count)))
        }
        return min(max(124, width * 0.24), narrowHome ? 146 : 176)
    }
    private var namePadding: CGFloat { expanded ? 12 : 8 }
    private var jerseyWidth: CGFloat { expanded ? 36 : 24 }
    private var statFont: Font { expanded ? .body : .subheadline }
    private var columnWidth: CGFloat { max(statWidth, (width - nameWidth) / CGFloat(max(1, columns.count))) }
    private var tableWidth: CGFloat { nameWidth + columnWidth * CGFloat(columns.count) }
    private var displayedHeight: CGFloat {
        let visibleRows = isHomePreview ? (expanded ? 4 : 7) : rows.count
        return rowHeight * CGFloat(visibleRows)
    }

    var body: some View {
        ScrollView(.horizontal) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    HStack(spacing: 0) {
                        if showsJerseys {
                            sortHeader("jersey", short: "#", label: "Jersey number").frame(width: jerseyWidth + namePadding)
                        }
                        sortHeader("name", short: "PLAYER", label: "Player name")
                    }
                        .frame(width: nameWidth, height: headingHeight)
                        .background(HubBallTheme.pinnedColumnSurface.overlay(Color.white.opacity(0.025)))
                        .visualEffect { view, geometry in view.offset(x: -geometry.frame(in: .scrollView(axis: .horizontal)).minX) }
                        .zIndex(1)
                    ForEach(columns) { column in
                        sortHeader(column.id, short: column.short, label: column.label)
                            .frame(width: columnWidth, height: headingHeight)
                    }
                }.background(Color.white.opacity(0.025))
                if isHomePreview {
                    ScrollView(.vertical) { tableRows }
                        .frame(height: displayedHeight)
                        .scrollBounceBehavior(.basedOnSize)
                        .accessibilityIdentifier("\(sport.key).pad.\(prefix).players")
                } else { tableRows }
            }.frame(width: tableWidth)
        }
        .frame(height: headingHeight + displayedHeight)
        .background(isHomePreview ? Color.clear : palette.panel)
        .clipShape(RoundedRectangle(cornerRadius: isHomePreview ? 0 : 12))
        .overlay { if !isHomePreview { RoundedRectangle(cornerRadius: 12).stroke(palette.line, lineWidth: 1) } }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .accessibilityIdentifier("\(sport.key).pad.\(prefix).table")
    }
    private var tableRows: some View {
        LazyVStack(spacing: 0) {
            ForEach(rows) { row in
                HStack(spacing: 0) {
                    Button { openPlayer(LabPlayerSelection(row: row, sport: sport)) } label: {
                        HStack(spacing: namePadding) {
                            if showsJerseys {
                                Text(row.jersey ?? "—").font(.caption.monospacedDigit()).foregroundStyle(palette.secondary).frame(width: jerseyWidth)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.name).font(statFont.weight(.medium)).lineLimit(expanded ? 2 : 1)
                                    .minimumScaleFactor(!expanded && !isHomePreview && sport == .nba ? 0.85 : 1)
                                if showsTeams {
                                    Text(sport.team(row.teamID)?.abbreviation ?? row.teamID).font(.caption).foregroundStyle(palette.secondary)
                                }
                            }
                        }
                            .frame(width: max(0, nameWidth - namePadding * 2), height: rowHeight, alignment: .leading).padding(.horizontal, namePadding)
                            .background(HubBallTheme.pinnedColumnSurface)
                    }
                    .buttonStyle(.plain).foregroundStyle(palette.ink)
                    .accessibilityHint("Open player profile")
                    .accessibilityLabel(row.name + (showsTeams ? ", " + (sport.team(row.teamID)?.fullName ?? row.teamID) : "")
                                        + (showsJerseys ? ", jersey \(row.jersey ?? "unavailable")" : ""))
                    .accessibilityIdentifier("\(sport.key).pad.\(prefix).player.\(showsTeams ? row.id : row.athleteID)")
                    .visualEffect { view, geometry in view.offset(x: -geometry.frame(in: .scrollView(axis: .horizontal)).minX) }
                    .zIndex(1)
                    ForEach(columns) { column in
                        Text(LabLeaderTable.display(row.stats[column.id])).font(statFont.monospacedDigit())
                            .lineLimit(1).minimumScaleFactor(expanded ? 1 : 0.8)
                            .fontWeight(sort == column.id ? .semibold : .regular)
                            .foregroundStyle(sort == column.id ? palette.ink : .white.opacity(0.78))
                            .frame(width: columnWidth, height: rowHeight)
                            .background(sort == column.id ? Color.white.opacity(0.035) : .clear)
                            .accessibilityLabel("\(row.name), \(column.label), \(LabLeaderTable.display(row.stats[column.id]))")
                            .accessibilityIdentifier("\(sport.key).pad.\(prefix).cell.\(showsTeams ? row.id : row.athleteID).\(column.id)")
                    }
                }.overlay(alignment: .bottom) { palette.line.frame(height: 0.5) }
            }
        }
    }
    private func sortHeader(_ key: String, short: String, label: String) -> some View {
        Button { onSort(key) } label: {
            HStack(spacing: 3) {
                Text(short).lineLimit(1).minimumScaleFactor(expanded ? 1 : 0.7)
                if sort == key { Image(systemName: ascending ? "arrow.up" : "arrow.down") }
            }.font((expanded ? Font.caption : .caption2).weight(.medium)).textCase(.uppercase).tracking(0.4)
                .padding(.horizontal, key == "name" ? namePadding : 4)
                .frame(maxWidth: .infinity, minHeight: headingHeight, alignment: key == "name" ? .leading : .center)
                .foregroundStyle(sort == key ? palette.ink : HubBallTheme.textTertiary)
        }.buttonStyle(.plain)
            .accessibilityLabel("Sort by \(label)")
            .accessibilityValue(sort == key ? (ascending ? "Ascending" : "Descending") : "Not sorted")
            .accessibilityIdentifier("\(sport.key).pad.\(prefix).column.\(key)")
    }
}
