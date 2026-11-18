import SwiftUI

struct LabPadStats: View {
    let session: NBASession
    let width: CGFloat
    let openPlayer: (LabPlayerSelection) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var scope = 0
    @State private var side = LabLeaderSide.offense
    @State private var mlbGroup = MLBPlayerGroup.batting
    @State private var search = ""
    @State private var sort = ""
    @State private var ascending = false
    private var palette: LabPadPalette { LabPadPalette() }
    private var columns: [LabLeaderColumn] {
        session.sport == .mlb ? mlbGroup.columns.map(\.leaderColumn) : session.sport.tableLeaderColumns(side)
    }
    private var sortKey: String { sort.isEmpty ? defaultSort : sort }
    private var defaultSort: String {
        if session.sport == .nhl { return side == .offense ? NHLPlayerStat.points.rawValue : NHLPlayerStat.wins.rawValue }
        if session.sport == .mlb { return mlbGroup == .batting ? MLBPlayerStat.homeRuns.rawValue : mlbGroup == .pitching ? MLBPlayerStat.pitchStrikeouts.rawValue : MLBPlayerStat.putouts.rawValue }
        return session.sport.leaderColumns(side)[0].id
    }
    private var section: NBASection<NBALeaders> { scope == 0 ? session.teamLeaders : scope == 1 ? session.conferenceLeaders : session.leagueLeaders }
    private var rows: [LabLeaderRow] {
        LabLeaderTable.rows(section.value, columns: columns, sort: sortKey, ascending: ascending, limit: scope == 0 ? nil : 20)
            .filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            if typeSize.usesExpandedReadingLayout || width < 760 {
                VStack(alignment: .leading, spacing: 16) { scopePicker; searchField }
            } else { HStack(spacing: 24) { scopePicker; searchField } }
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(scope == 0 ? "\(session.team.name) statistics" : scope == 1 ? "\(session.team.conference) statistics" : "\(session.sport.rawValue) statistics")
                        .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    if let season = section.value?.season { Text(season).font(.subheadline).foregroundStyle(palette.secondary) }
                }
                Spacer(minLength: 8)
            }
            if session.sport == .mlb {
                Picker("Stat group", selection: $mlbGroup) {
                    ForEach(MLBPlayerGroup.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
            } else if session.sport != .nba {
                Picker("Stat group", selection: $side) {
                    ForEach(LabLeaderSide.allCases, id: \.self) {
                        Text(session.sport == .nhl ? ($0 == .offense ? "Skaters" : "Goalies") : $0.rawValue).tag($0)
                    }
                }.pickerStyle(.segmented)
            }
            LabPadSectionStatus(section: section)
            if section.value != nil {
                if rows.isEmpty { ContentUnavailableView.search(text: search) }
                else {
                    LabPadStatTable(rows: rows, columns: columns, width: width, sort: sortKey, ascending: ascending,
                                    sport: session.sport, prefix: "leaders", visibleRows: nil,
                                    onSort: changeSort, openPlayer: openPlayer, showsTeams: scope != 0)
                }
            }
            Text(notes).font(.footnote).foregroundStyle(palette.secondary)
        }
        .onChange(of: side) { _, _ in sort = ""; ascending = false }
        .onChange(of: mlbGroup) { _, _ in sort = ""; ascending = false }
        .accessibilityElement(children: .contain).accessibilityIdentifier("lab.pad.stats")
    }
    private var scopePicker: some View {
        Picker("Statistics scope", selection: $scope) {
            Text("Team").tag(0); Text(session.team.conference).tag(1); Text(session.sport.rawValue).tag(2)
        }.pickerStyle(.segmented).frame(maxWidth: 440)
            .accessibilityIdentifier("lab.pad.stats.scope")
    }
    private var searchField: some View {
        TextField("Find a player", text: $search).textFieldStyle(.roundedBorder)
            .frame(maxWidth: typeSize.usesExpandedReadingLayout || width < 760 ? .infinity : 300)
            .accessibilityIdentifier("lab.pad.stats.search")
    }
    private func changeSort(_ key: String) {
        if sortKey == key { ascending.toggle() } else { sort = key; ascending = key == "name" }
    }
    private var notes: String {
        let context: String
        switch session.sport {
        case .nba: context = (session.usesNBABDL ? "Per-game averages. 3PM/G is per game; shooting columns are percentages." : "Per-game averages. 3PM is a season total; shooting columns are percentages.") + " No minimum-games or attempts qualification."
        case .mlb: context = "Reported regular-season totals. IP counts innings and outs. Rate columns have no minimum-attempts qualification."
        case .nfl: context = "Regular-season totals, including all teams played for. Team labels follow current provider assignments."
        case .nhl: context = "Season totals across all teams. Rate sorts have no minimum-games qualification."
        }
        return context + " A dash means unavailable." + (scope == 0 ? "" : " Showing the first 20 in the selected sort order.")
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
    let visibleRows: Int?
    let onSort: (String) -> Void
    let openPlayer: (LabPlayerSelection) -> Void
    var showsTeams = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 48
    @ScaledMetric(relativeTo: .body) private var statWidth: CGFloat = 82
    @ScaledMetric(relativeTo: .caption) private var headingHeight: CGFloat = 44
    private var palette: LabPadPalette { LabPadPalette() }
    private var nameWidth: CGFloat { typeSize.usesExpandedReadingLayout ? min(max(150, width * 0.5), 460) : min(max(150, width * 0.31), 260) }
    private var columnWidth: CGFloat { max(statWidth, (width - nameWidth) / CGFloat(max(1, columns.count))) }
    private var tableWidth: CGFloat { nameWidth + columnWidth * CGFloat(columns.count) }
    private var displayedHeight: CGFloat { rowHeight * CGFloat(visibleRows.map { min(max(rows.count, 1), $0) } ?? rows.count) }

    var body: some View {
        ScrollView(.horizontal) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    sortHeader("name", short: "PLAYER", label: "Player name")
                        .frame(width: nameWidth, height: headingHeight, alignment: .leading)
                        .background(palette.raised)
                        .visualEffect { view, geometry in view.offset(x: -geometry.frame(in: .scrollView(axis: .horizontal)).minX) }
                        .zIndex(1)
                    ForEach(columns) { column in
                        sortHeader(column.id, short: column.short, label: column.label)
                            .frame(width: columnWidth, height: headingHeight)
                    }
                }.background(palette.raised)
                if visibleRows != nil {
                    ScrollView(.vertical) { tableRows }
                        .frame(height: displayedHeight)
                        .scrollBounceBehavior(.basedOnSize)
                        .accessibilityIdentifier("\(sport.key).pad.\(prefix).players")
                } else { tableRows }
            }.frame(width: tableWidth)
        }
        .frame(height: headingHeight + displayedHeight)
        .background(palette.panel)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).stroke(palette.line, lineWidth: 1) }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .accessibilityIdentifier("\(sport.key).pad.\(prefix).table")
    }
    private var tableRows: some View {
        LazyVStack(spacing: 0) {
            ForEach(rows) { row in
                HStack(spacing: 0) {
                    Button { openPlayer(LabPlayerSelection(row: row, sport: sport)) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name).font(.body.weight(.medium)).lineLimit(typeSize.usesExpandedReadingLayout ? 2 : 1)
                            if showsTeams {
                                Text(sport.team(row.teamID)?.abbreviation ?? row.teamID).font(.caption).foregroundStyle(palette.secondary)
                            }
                        }
                            .frame(width: max(0, nameWidth - 24), height: rowHeight, alignment: .leading).padding(.horizontal, 12)
                            .background(palette.panel)
                    }
                    .buttonStyle(.plain).foregroundStyle(palette.ink)
                    .accessibilityHint("Open player profile")
                    .accessibilityLabel(row.name + (showsTeams ? ", " + (sport.team(row.teamID)?.fullName ?? row.teamID) : ""))
                    .accessibilityIdentifier("\(sport.key).pad.\(prefix).player.\(showsTeams ? row.id : row.athleteID)")
                    .visualEffect { view, geometry in view.offset(x: -geometry.frame(in: .scrollView(axis: .horizontal)).minX) }
                    .zIndex(1)
                    ForEach(columns) { column in
                        Text(LabLeaderTable.display(row.stats[column.id])).font(.body.monospacedDigit())
                            .foregroundStyle(sort == column.id ? palette.ink : palette.secondary)
                            .frame(width: columnWidth, height: rowHeight)
                            .background(sort == column.id ? palette.accent.opacity(0.05) : .clear)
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
                Text(short)
                if sort == key { Image(systemName: ascending ? "arrow.up" : "arrow.down") }
            }.font(.caption.weight(.semibold)).padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: headingHeight, alignment: key == "name" ? .leading : .center)
                .foregroundStyle(sort == key ? palette.accent : palette.secondary)
        }.buttonStyle(.plain)
            .accessibilityLabel("Sort by \(label)")
            .accessibilityValue(sort == key ? (ascending ? "Ascending" : "Descending") : "Not sorted")
            .accessibilityIdentifier("\(sport.key).pad.\(prefix).column.\(key)")
    }
}
