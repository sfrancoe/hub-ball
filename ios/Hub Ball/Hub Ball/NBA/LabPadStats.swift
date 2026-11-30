import SwiftUI

struct LabPadStats: View {
    let session: NBASession
    let width: CGFloat
    let openPlayer: (LabPlayerSelection) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var scope = 0
    @State private var selection: LabStatsGroup?
    @State private var search = ""
    @State private var sort = ""
    @State private var ascending = false
    private var palette: LabPadPalette { LabPadPalette() }
    private var group: LabStatsGroup {
        selection ?? (session.sport == .mlb ? .batting : .offense)
    }
    private var groupPicker: Binding<LabStatsGroup> {
        Binding(get: { group }, set: { selection = $0 })
    }
    private var columns: [LabLeaderColumn] { group.columns(for: session.sport) }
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
            VStack(alignment: .leading, spacing: 4) {
                Text(group == .fantasy ? "Fantasy football" : scope == 0 ? "\(session.team.name) statistics" : scope == 1 ? "\(session.team.conference) statistics" : "\(session.sport.rawValue) statistics")
                    .font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                if group != .fantasy, let season = section.value?.season {
                    Text(season).font(.subheadline).foregroundStyle(palette.secondary)
                }
            }
            if width < 500 || typeSize.usesExpandedReadingLayout {
                categories.pickerStyle(.menu).frame(minHeight: 44)
            } else {
                categories.pickerStyle(.segmented).frame(maxWidth: 480)
            }
            if group == .fantasy {
                scopePicker
                NFLFantasyView(session: session, scope: scope)
            } else {
                if typeSize.usesExpandedReadingLayout || width < 670 {
                    VStack(alignment: .leading, spacing: 12) { if group != .allPlayers { scopePicker }; searchField }
                } else {
                    HStack(spacing: 16) { if group != .allPlayers { scopePicker }; Spacer(minLength: 0); searchField }
                }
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
            session.setStatsGroup(roster: false, fantasy: false)
        }
        .onChange(of: group) { _, newGroup in
            sort = ""
            ascending = newGroup == .allPlayers
            if newGroup == .allPlayers { scope = 0 }
            updateVisibility()
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("lab.pad.stats")
    }
    private func updateVisibility() {
        session.setStatsGroup(roster: group == .allPlayers, fantasy: group == .fantasy)
    }
    private var categories: some View {
        Picker("Stat group", selection: groupPicker) {
            ForEach(LabStatsGroup.groups(for: session.sport), id: \.self) { option in
                Text(option.title(for: session.sport)).tag(option)
            }
        }.accessibilityIdentifier("lab.pad.stats.group")
    }
    private var scopePicker: some View {
        Picker("Statistics scope", selection: $scope) {
            Text("Team").tag(0); Text(session.team.conference).tag(1); Text(session.sport.rawValue).tag(2)
        }.pickerStyle(.segmented).frame(maxWidth: 440)
            .accessibilityIdentifier("lab.pad.stats.scope")
    }
    private var searchField: some View {
        TextField("Find a player", text: $search).textFieldStyle(.roundedBorder)
            .frame(maxWidth: typeSize.usesExpandedReadingLayout || width < 670 ? .infinity : 300)
            .accessibilityIdentifier("lab.pad.stats.search")
    }
    private func changeSort(_ key: String) {
        if sortKey == key { ascending.toggle() } else { sort = key; ascending = ["name", "jersey"].contains(key) }
    }
    private var notes: String {
        let context: String
        switch session.sport {
        case .nba: context = (session.usesNBABDL ? "Per-game averages. 3PM/G is per game; shooting columns are percentages." : "Per-game averages. 3PM is a season total; shooting columns are percentages.") + " No minimum-games or attempts qualification."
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
        return scaledRowHeight * (compactHome ? 0.5 : 0.75)
    }
    private var statWidth: CGFloat {
        if expanded { return scaledStatWidth }
        return scaledStatWidth * (narrowHome ? 40 : compactHome ? 44 : 52) / 82
    }
    private var headingHeight: CGFloat {
        if expanded { return scaledHeadingHeight }
        return scaledHeadingHeight * (compactHome ? 24 : 33) / 44
    }
    private var nameWidth: CGFloat { expanded ? min(max(150, width * 0.5), 460) : min(max(124, width * 0.24), narrowHome ? 146 : 176) }
    private var namePadding: CGFloat { expanded ? 12 : 8 }
    private var jerseyWidth: CGFloat { expanded ? 36 : 24 }
    private var statFont: Font { expanded ? .body : .subheadline }
    private var columnWidth: CGFloat { max(statWidth, (width - nameWidth) / CGFloat(max(1, columns.count))) }
    private var tableWidth: CGFloat { nameWidth + columnWidth * CGFloat(columns.count) }
    private var displayedHeight: CGFloat {
        let visibleRows = isHomePreview ? (expanded ? 5 : 8) : rows.count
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
                        .background(palette.raised)
                        .visualEffect { view, geometry in view.offset(x: -geometry.frame(in: .scrollView(axis: .horizontal)).minX) }
                        .zIndex(1)
                    ForEach(columns) { column in
                        sortHeader(column.id, short: column.short, label: column.label)
                            .frame(width: columnWidth, height: headingHeight)
                    }
                }.background(palette.raised)
                if isHomePreview {
                    ScrollView(.vertical) { tableRows }
                        .frame(height: displayedHeight)
                        .scrollBounceBehavior(.basedOnSize)
                        .accessibilityIdentifier("\(sport.key).pad.\(prefix).players")
                } else { tableRows }
            }.frame(width: tableWidth)
        }
        .frame(height: headingHeight + displayedHeight)
        .background(palette.panel)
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
                                if showsTeams {
                                    Text(sport.team(row.teamID)?.abbreviation ?? row.teamID).font(.caption).foregroundStyle(palette.secondary)
                                }
                            }
                        }
                            .frame(width: max(0, nameWidth - namePadding * 2), height: rowHeight, alignment: .leading).padding(.horizontal, namePadding)
                            .background(palette.panel)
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
                Text(short).lineLimit(1).minimumScaleFactor(expanded ? 1 : 0.7)
                if sort == key { Image(systemName: ascending ? "arrow.up" : "arrow.down") }
            }.font((expanded ? Font.caption : .caption2).weight(.semibold))
                .padding(.horizontal, key == "name" ? namePadding : 4)
                .frame(maxWidth: .infinity, minHeight: headingHeight, alignment: key == "name" ? .leading : .center)
                .foregroundStyle(sort == key ? palette.accent : palette.secondary)
        }.buttonStyle(.plain)
            .accessibilityLabel("Sort by \(label)")
            .accessibilityValue(sort == key ? (ascending ? "Ascending" : "Descending") : "Not sorted")
            .accessibilityIdentifier("\(sport.key).pad.\(prefix).column.\(key)")
    }
}
