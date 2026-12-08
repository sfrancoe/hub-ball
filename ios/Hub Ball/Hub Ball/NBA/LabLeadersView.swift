import SwiftUI

struct LabLeadersView: View {
    let session: NBASession
    @Binding var teamID: String
    @AppStorage private var group: LabStatsGroup
    @State private var scope = 0
    @State private var selectedPlayer: LabPlayerSelection?
    @State private var sort: String
    @State private var ascending = false
    @Environment(\.dynamicTypeSize) private var typeSize
    private var subscriptions: HubBallSubscriptionStore { .shared }
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight = LabStatTableStyle.rowHeight
    @ScaledMetric(relativeTo: .subheadline) private var playerFontSize = LabStatTableStyle.fontSize
    @ScaledMetric(relativeTo: .caption) private var jerseyWidth: CGFloat = 32
    @ScaledMetric(relativeTo: .caption) private var columnWidth = LabStatTableStyle.columnWidth
    @ScaledMetric(relativeTo: .caption) private var headerHeight = LabStatTableStyle.headerHeight
    init(session: NBASession, teamID: Binding<String>) {
        self.session = session
        self._teamID = teamID
        let initial = LabStatsGroup(rawValue: UserDefaults.standard.string(forKey: "lab.stats.group.\(session.sport.key)") ?? "") ?? (session.sport == .mlb ? .batting : .offense)
        _group = AppStorage(wrappedValue: initial, "lab.stats.group.\(session.sport.key)")
        _sort = State(initialValue: initial.initialSort(for: session.sport))
        _ascending = State(initialValue: initial == .allPlayers)
    }
    private var cellHeight: CGFloat { [LabSport.mlb, .nfl, .nhl].contains(session.sport) ? rowHeight * (24.0 / 30.0) : rowHeight }
    private var rowLayoutID: String { "\(scope):\(group.rawValue):\(sort):\(ascending)" }
    private var columns: [LabLeaderColumn] { group.columns(for: session.sport) }
    private var section: NBASection<NBALeaders> {
        switch scope {
        case 1: session.conferenceLeaders
        case 2: session.leagueLeaders
        default: session.teamLeaders
        }
    }
    private var allPlayers: Bool { group == .allPlayers }
    private var rows: [LabLeaderRow] {
        if allPlayers {
            return LabLeaderTable.allPlayerRows(section.value, roster: session.rosterEntries, columns: columns, sort: sort, ascending: ascending)
        }
        return LabLeaderTable.rows(section.value, columns: columns, sort: sort, ascending: ascending, limit: scope == 0 ? nil : 20)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LabTeamScopePicker(team: session.team, teamID: $teamID, scope: $scope, identifier: "leaders", showsScopes: !allPlayers)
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
                    secondaryAction: { scope = 0 }
                )
            } else {
            Picker("Stat group", selection: $group) {
                ForEach(LabStatsGroup.groups(for: session.sport), id: \.self) { choice in
                    Text(choice.title(for: session.sport)).tag(choice)
                }
            }
            .pickerStyle(.segmented)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityIdentifier("\(session.sport.key).leaders.side")
            NBASectionStatus(section: section)
            if allPlayers { LabRosterStatus(session: session) }
            if allPlayers ? session.rosterAvailable : section.value != nil {
                let players = rows
                if players.isEmpty {
                    Text(allPlayers ? "No players available." : "No player statistics available.")
                        .font(.subheadline).foregroundStyle(AppColor.boneDim)
                } else { table(players) }
            }
            Text("Tap a column to sort · Swipe for more stats")
                .font(.caption2).foregroundStyle(AppColor.boneMuted)
            if session.sport == .nfl, columns.contains(where: { $0.id == "passesDefended" }),
               let feed = section.value, !feed.categories.contains(where: { $0.id == "passesDefended" }) {
                Text("Passes defended temporarily unavailable.").font(.caption).foregroundStyle(AppColor.boneDim)
            }
            Text(statNotes).font(.caption2).foregroundStyle(AppColor.boneDim)
            }
        }
        .sheet(item: $selectedPlayer) { selection in LabPlayerProfileView(selection: selection, session: session) }
        .onAppear { session.setRosterVisible(allPlayers) }
        .onChange(of: group) { _, value in
            sort = value.initialSort(for: session.sport)
            ascending = value == .allPlayers
            if allPlayers { scope = 0 }
            session.setRosterVisible(allPlayers)
        }
    }
    private var statNotes: String {
        let context: String
        switch session.sport {
        case .nba:
            let threes = session.usesNBABDL ? "3PM/G is per game" : "3PM is a season total"
            context = "Per-game averages; \(threes). Shooting columns are percentages. No minimum-games or attempts qualification."
        case .nfl: context = "Regular-season totals, including all teams played for. Team labels follow current provider assignments. A dash means the source does not report that stat for the player."
        case .nhl: context = "Season totals across all teams. MULTI marks players associated with multiple clubs. Rate sorts have no minimum-games qualification."
        case .mlb: context = "Reported regular-season totals. Team labels follow the season row. Rate columns have no minimum-attempts qualification. IP counts innings and outs; a dash means unavailable."
        }
        return (allPlayers ? "All rostered players; jersey numbers sort low to high by default. Missing numbers and stats display a dash. " : "") + context + (session.usesBDL ? "" : " Team stints are listed separately.") + (scope == 0 ? "" : " Showing the first 20 in the selected sort order.")
    }
    private func table(_ players: [LabLeaderRow]) -> some View {
        GeometryReader { geometry in
            let playerWidth = min(geometry.size.width * (typeSize.usesExpandedReadingLayout ? 0.38 : 0.30),
                                  typeSize.usesExpandedReadingLayout ? 200 : 132)
            HStack(alignment: .top, spacing: 0) {
                if allPlayers {
                    VStack(spacing: 0) {
                        sortButton("jersey", title: "#", label: "Jersey number")
                            .frame(width: jerseyWidth, height: headerHeight)
                        ForEach(players) { row in
                            Text(LabLeaderTable.jerseyNumber(row.jersey) == nil ? "—" : row.jersey ?? "—")
                                .font(.system(size: playerFontSize).monospacedDigit())
                                .lineLimit(1).minimumScaleFactor(0.6)
                                .frame(width: jerseyWidth, height: cellHeight)
                                .background(rowBackground(row))
                                .overlay(alignment: .bottom) { Rectangle().fill(AppColor.rule).frame(height: 0.5) }
                                .accessibilityLabel("\(row.name), jersey number, \(row.jersey ?? "unavailable")")
                                .accessibilityIdentifier("\(session.sport.key).leaders.jersey.\(row.id)")
                        }.id(rowLayoutID)
                    }
                }
                VStack(spacing: 0) {
                    sortButton("name", title: "PLAYER", label: "Player name")
                        .frame(width: playerWidth, height: headerHeight, alignment: .leading)
                    ForEach(players) { row in
                        let short = LabLeaderTable.shortName(row.name)
                        let duplicate = players.contains { $0.id != row.id && LabLeaderTable.shortName($0.name) == short && $0.name != row.name }
                        let name = duplicate ? row.name : short
                        let team = scope == 0 ? "" : " · " + (session.sport.team(row.teamID)?.abbreviation ?? row.teamID)
                        Button { selectedPlayer = LabPlayerSelection(row: row, sport: session.sport) } label: {
                            Text("\(Text(name).foregroundStyle(scope != 0 && row.teamID == session.team.id ? AppColor.amber : AppColor.bone))\(Text(team).foregroundStyle(AppColor.boneMuted))")
                                .font(.system(size: playerFontSize, weight: scope != 0 && row.teamID == session.team.id ? .semibold : .regular))
                                .lineLimit(1).minimumScaleFactor(0.6).allowsTightening(true)
                                .accessibilityLabel(row.name + (scope == 0 ? "" : ", " + (session.sport.team(row.teamID)?.fullName ?? row.teamID)))
                                .padding(.horizontal, 6)
                                .frame(width: playerWidth, height: cellHeight, alignment: .leading)
                                .background(rowBackground(row))
                                .overlay(alignment: .bottom) { Rectangle().fill(AppColor.rule).frame(height: 0.5) }
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Open player profile")
                        .accessibilityIdentifier("\(session.sport.key).leaders.player.\(row.id)")
                    }
                    .id(rowLayoutID)
                }
                .frame(width: playerWidth)
                .clipped()
                ScrollView(.horizontal) {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            ForEach(columns) { column in
                                sortButton(column.id, title: column.short, label: column.label)
                                    .frame(width: columnWidth, height: headerHeight)
                            }
                        }
                        ForEach(players) { row in
                            HStack(spacing: 0) {
                                ForEach(columns) { column in
                                    Text(LabLeaderTable.display(row.stats[column.id]))
                                        .font(.system(size: playerFontSize).monospacedDigit())
                                        .lineLimit(1).minimumScaleFactor(0.6)
                                        .foregroundStyle(sort == column.id ? AppColor.bone : AppColor.boneDim)
                                        .frame(width: columnWidth, height: cellHeight)
                                        .background(sort == column.id ? AppColor.amber.opacity(0.05) : .clear)
                                        .accessibilityLabel("\(row.name), \(column.label), \(LabLeaderTable.display(row.stats[column.id]))")
                                        .accessibilityIdentifier("\(session.sport.key).leaders.cell.\(row.id).\(column.id)")
                                }
                            }.background(rowBackground(row))
                                .overlay(alignment: .bottom) { Rectangle().fill(AppColor.rule).frame(height: 0.5) }
                        }
                        .id(rowLayoutID)
                    }.padding(.bottom, 5)
                }
                .id(group.rawValue)
                .accessibilityIdentifier("\(session.sport.key).leaders.statsTable")
            }
        }
        .frame(height: headerHeight + cellHeight * CGFloat(players.count) + 5)
    }
    private func rowBackground(_ row: LabLeaderRow) -> Color {
        scope != 0 && row.teamID == session.team.id ? AppColor.amber.opacity(0.04) : AppColor.nightRaised
    }
    private func sortButton(_ key: String, title: String, label: String) -> some View {
        NBAPlayerSortHeader(title: title, label: label, selected: sort == key, ascending: ascending) {
            if sort == key { ascending.toggle() }
            else { sort = key; ascending = key == "name" || key == "jersey" }
        }
        .accessibilityIdentifier("\(session.sport.key).leaders.column.\(key)")
    }
}
