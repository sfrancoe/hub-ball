import SwiftUI

struct NBAGamesView: View {
    let session: NBASession
    @Binding var teamID: String
    let open: (NBAGame) -> Void
    var availableHeight: CGFloat? = nil
    @State private var calendarOffset: CGFloat = 70
    @State private var scope = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var weeklyNFL: Bool { session.sport == .nfl && horizontalSizeClass != .regular }

    private var teamGames: [NBAGame] {
        NBASession.mergeSchedule(session.schedule.value?.games ?? [],
            scoreboard: session.scoreboard.value ?? [])
    }
    private var games: [NBAGame] {
        if scope == 0 { return teamGames.sorted { $0.date < $1.date } }
        return (session.gamesDay.value ?? []).filter { game in
            scope == 2 || session.sport.team(game.home.teamID)?.conference == session.team.conference
                || session.sport.team(game.away.teamID)?.conference == session.team.conference
        }
    }
    private var groups: [LabGameDay] { LabGameDay.group(games) }
    private var teamRecords: [String: String] {
        guard session.sport == .nfl else { return [:] }
        return (session.standings.value ?? []).reduce(into: [:]) { records, standing in
            records[standing.id] = standing.ties == "0"
                ? "\(standing.wins)–\(standing.losses)"
                : session.sport.record(standing)
        }
    }

    var body: some View {
        let records = teamRecords
        VStack(alignment: .leading, spacing: 10) {
            LabTeamScopePicker(team: session.team, teamID: $teamID, scope: $scope, identifier: "games")
            if scope == 0 {
                NBASectionStatus(section: session.schedule)
            } else {
                dateNavigation
                NBASectionStatus(section: session.gamesDay)
                if !weeklyNFL, session.gamesDay.value != nil && !games.isEmpty {
                    Text("\(games.count) games · \(games.filter(\.isLive).count) live · \(games.filter(\.isFinal).count) final")
                        .font(.caption).foregroundStyle(AppColor.boneDim)
                }
            }
            if scope == 0 {
                let coordinateSpaceName = "\(session.sport.key).games.content"
                LabTeamCalendar(games: games, sport: session.sport, teamID: session.team.id, open: open,
                                availableHeight: availableHeight.map { max(0, $0 - calendarOffset) }, teamRecords: records)
                    .id("\(session.sport.key):\(session.team.id)")
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(coordinateSpaceName)).minY } action: { calendarOffset = $0 }
            } else {
            LazyVStack(alignment: .leading, spacing: weeklyNFL && !typeSize.isAccessibilitySize ? 8 : 12) {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(group.date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                            .font(.caption.weight(.bold)).foregroundStyle(AppColor.amber)
                            .accessibilityAddTraits(.isHeader)
                        VStack(spacing: 0) {
                            ForEach(group.games) { game in
                                LabCompactGameRow(game: game, favorite: session.team.id, sport: session.sport,
                                                  teamRecords: records, open: { open(game) })
                                    .accessibilityIdentifier("\(session.sport.key).games.row.\(game.id)")
                                Divider().overlay(AppColor.rule)
                            }
                        }.background(AppColor.nightRaised)
                    }
                }
            }
            }
            if games.isEmpty && (scope == 0 ? session.schedule.value != nil : session.gamesDay.value != nil) {
                Text(scope == 0 ? "No games in this view." : weeklyNFL ? "No games scheduled for this week." : "No games scheduled for this date.")
                    .font(.subheadline).foregroundStyle(AppColor.boneDim).padding(.vertical, 20)
                    .accessibilityIdentifier("\(session.sport.key).games.empty")
            }
        }
        .coordinateSpace(name: "\(session.sport.key).games.content")
        .onChange(of: scope, initial: true) { _, scope in session.setLeagueCalendarVisible(scope != 0, weekly: weeklyNFL) }
        .onChange(of: session.gamesDate) { _, _ in
            if scope != 0 { Task { _ = await session.load("games-day") } }
        }
    }

    private var dateNavigation: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) { previousDay; datePicker; nextDay; todayButton }
            VStack(alignment: .leading, spacing: 4) {
                datePicker
                HStack { previousDay; Spacer(); todayButton; Spacer(); nextDay }
            }
        }
    }
    private var datePicker: some View {
        Group {
        if weeklyNFL {
            VStack(spacing: 2) {
                Text(NFLLeagueCalendar.title(session.gamesDay.value ?? []))
                    .font(.headline).accessibilityIdentifier("nfl.games.week")
                Text(NFLLeagueCalendar.rangeLabel(session.gamesDate)).font(.caption).foregroundStyle(AppColor.boneDim)
            }.frame(maxWidth: .infinity)
        } else {
        DatePicker("Game date", selection: Binding(get: { session.gamesDate }, set: { session.selectGamesDate($0) }), displayedComponents: .date)
            .labelsHidden().fixedSize().frame(maxWidth: .infinity)
            .accessibilityIdentifier("\(session.sport.key).games.date")
        }
        }
    }
    private var previousDay: some View {
        Button { moveDate(-1) } label: {
            Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold)).frame(width: 44, height: 44)
        }.accessibilityLabel(weeklyNFL ? "Previous week" : "Previous day").accessibilityIdentifier("\(session.sport.key).games.previous")
    }
    private var nextDay: some View {
        Button { moveDate(1) } label: {
            Image(systemName: "chevron.right").font(.system(size: 20, weight: .semibold)).frame(width: 44, height: 44)
        }.accessibilityLabel(weeklyNFL ? "Next week" : "Next day").accessibilityIdentifier("\(session.sport.key).games.next")
    }
    private var todayButton: some View {
        Button(weeklyNFL ? "This week" : "Today") { session.selectGamesDate(.now) }
            .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            .disabled(Calendar.current.isDateInToday(session.gamesDate))
            .accessibilityIdentifier("\(session.sport.key).games.today")
    }
    private func moveDate(_ offset: Int) {
        if let date = Calendar.current.date(byAdding: .day, value: weeklyNFL ? offset * 7 : offset, to: session.gamesDate) { session.selectGamesDate(date) }
    }
}

private struct LabCompactGameRow: View {
    let game: NBAGame
    let favorite: String
    let sport: LabSport
    let teamRecords: [String: String]
    let open: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private var compactNFL: Bool { sport == .nfl && horizontalSizeClass != .regular && !typeSize.isAccessibilitySize }
    private var broadcast: String { game.scheduleBroadcast(for: sport) }
    private var status: String {
        if game.isFinal && (game.home.teamID == favorite || game.away.teamID == favorite) {
            let result = game.won(favorite).map { $0 ? "W" : "L" } ?? "T"
            return "\(result) · \(game.status)"
        }
        if game.isLive {
            let trimmed = game.status.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Live" : trimmed
        }
        if game.completed || game.status.localizedCaseInsensitiveContains("postpon")
            || game.status.localizedCaseInsensitiveContains("cancel") || game.status.localizedCaseInsensitiveContains("TBD") {
            return game.status
        }
        return game.date.formatted(date: .omitted, time: .shortened)
    }
    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) { teams; gameDetails }
            } else {
                HStack(spacing: 14) {
                    teams
                    gameDetails.frame(width: 96, alignment: .trailing)
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, compactNFL ? 4 : 9)
        .background(involvesFavorite ? AppColor.amber.opacity(0.06) : .clear)
        .accessibilityElement(children: .contain)
    }
    private var involvesFavorite: Bool { game.home.teamID == favorite || game.away.teamID == favorite }
    private var teams: some View {
        VStack(spacing: compactNFL ? 2 : 5) {
            ForEach([game.away, game.home], id: \.teamID) { side in
                HStack(spacing: 8) {
                    LabTeamLink(sport: sport, teamID: side.teamID, gameAction: sport == .nfl ? open : nil) {
                        teamLabel(side)
                            .font(.subheadline.weight(side.teamID == favorite ? .bold : .regular))
                            .foregroundStyle(side.teamID == favorite ? AppColor.amber : AppColor.bone)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : sport == .nfl ? 2 : 1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Button(action: open) {
                        Group {
                            if game.isLive || game.isFinal {
                                Text(side.score.map(String.init) ?? "—").font(.subheadline.weight(.semibold).monospacedDigit()).fixedSize()
                            } else {
                                Text(side.teamID == game.home.teamID ? "H" : "A").font(.caption2).foregroundStyle(AppColor.boneMuted)
                            }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel("Game details: \(side.name), \(side.score.map(String.init) ?? "no score")")
                }
            }
        }
    }
    @ViewBuilder private func teamLabel(_ side: NBASide) -> some View {
        let name = sport.team(side.teamID)?.name ?? side.name
        if let record = teamRecords[side.teamID] {
            let recordLabel = Text("(\(record))").font(.caption).foregroundStyle(AppColor.boneDim).monospacedDigit()
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(name)
                    recordLabel
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                    recordLabel
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(name) (\(record))")
        } else {
            Text(name)
        }
    }
    private var gameDetails: some View {
        Button(action: open) { detail.frame(minHeight: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityLabel("Game details: \(game.away.name) at \(game.home.name), \(status)\(broadcast.isEmpty ? "" : ", \(broadcast)")")
            .accessibilityIdentifier("\(sport.key).gameDetails.\(game.id)")
    }
    private var detail: some View {
        VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 4) {
            Text(status).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(game.isLive ? AppColor.amber : AppColor.boneDim)
            if !broadcast.isEmpty {
                Text(broadcast).font(.caption2).foregroundStyle(sport == .nfl ? AppColor.boneDim : AppColor.boneMuted)
                    .lineLimit(typeSize.isAccessibilitySize || sport == .nfl ? nil : 2)
                    .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
            }
        }
    }
}

struct NBAStandingsView: View {
    let session: NBASession
    var availableHeight: CGFloat? = nil
    @State private var tablesOffset: CGFloat = 54
    @State private var conference = "East"
    @State private var scope = "Division"
    @Environment(\.dynamicTypeSize) private var typeSize
    private var compactNFL: Bool { session.sport == .nfl && !typeSize.isAccessibilitySize }
    var body: some View {
        if session.sport == .nfl {
            VStack(alignment: .leading, spacing: 10) { content }
                .coordinateSpace(name: "nfl.standings.content")
        } else {
            content
        }
    }

    @ViewBuilder private var content: some View {
        if [.nba, .nfl, .nhl].contains(session.sport) {
            HStack(spacing: 6) {
                conferenceButton(session.sport.conferences[0])
                Picker("Standings view", selection: $scope) {
                    Text("Division").tag("Division")
                    Text("Overall").tag("Overall")
                }.pickerStyle(.segmented)
                    .accessibilityIdentifier("\(session.sport.key).standingsScope")
                conferenceButton(session.sport.conferences[1])
            }.onAppear { conference = session.team.conference }
        } else {
            Picker("Conference", selection: $conference) {
                ForEach(session.sport.conferences, id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.segmented).onAppear { conference = session.team.conference }
            Picker("Standings view", selection: $scope) {
                Text("Division").tag("Division")
                Text("Overall").tag("Overall")
            }.pickerStyle(.segmented).accessibilityIdentifier("\(session.sport.key).standingsScope")
        }
        NBASectionStatus(section: session.standings)
        if session.sport.hasDivisionStandings && scope == "Division" {
            VStack(spacing: compactNFL ? 6 : 10) {
            ForEach(LabStandingsDivision.groups(session.standings.value ?? [], sport: session.sport, conference: conference)) { division in
                VStack(alignment: .leading, spacing: 8) {
                    if ![.nba, .nfl].contains(session.sport) { Text(division.name).font(.headline).foregroundStyle(AppColor.amber)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("\(session.sport.key).division.\(division.name)")
                    }
                    standingsTable(division.rows, divisionRanks: true, title: [.nba, .nfl].contains(session.sport) ? division.name : "TEAM")
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("\(session.sport.key).standingsGroup.\(division.name)")
            }
            }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("nfl.standings.content")).minY } action: {
                if compactNFL { tablesOffset = $0 }
            }
        } else {
            standingsTable((session.standings.value ?? []).filter { $0.conference == conference })
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("nfl.standings.content")).minY } action: {
                    if compactNFL { tablesOffset = $0 }
                }
        }
        if session.sport == .nba { DisclosureGroup("About these standings") { Text(scope == "Division" ? "Teams are ranked within each division. GB is games behind the division leader. Playoff and play-in positions are shown in Overall." : "Positions 1–6 are direct playoff places; 7–10 are play-in positions. These are current positions, not clinched berths. Ties follow the source's seed order.")
            .font(.caption).foregroundStyle(AppColor.boneDim)
            }.font(.caption).foregroundStyle(AppColor.boneDim)
        } else if session.sport != .nfl {
            Text(session.sport == .nhl ? "W–L–OT: wins, regulation losses and overtime/shootout losses. PTS: standings points. Ordered by points and available record tiebreakers from BALLDONTLIE. Head-to-head tiebreaks are unavailable; these are not official playoff seeds." : session.sport == .nfl ? "W–L–T: wins, losses and ties. GB is games behind the \(scope == "Division" ? "division" : "conference") leader. D marks the current division leader. Rankings follow BALLDONTLIE’s conference seeds within each group; these are current standings, not clinched playoff berths." : "W–L: wins and losses. GB is games behind the \(scope == "Division" ? "division" : "league") leader. Records come from BALLDONTLIE; these are current standings, not clinched playoff berths.")
                .font(.caption).foregroundStyle(AppColor.boneDim)
        }
    }

    private func conferenceButton(_ side: String) -> some View {
        Button { conference = side } label: {
            Text(side).font(.system(size: 13, weight: .semibold))
                .frame(width: 52, height: 32)
                .foregroundStyle(conference == side ? AppColor.bone : AppColor.boneMuted)
                .background(conference == side ? AppColor.boneMuted.opacity(0.35) : .clear,
                            in: RoundedRectangle(cornerRadius: 7))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityAddTraits(conference == side ? .isSelected : [])
            .accessibilityIdentifier("\(session.sport.key).standingsConference.\(side)")
    }

    private func isDivisionLeader(_ row: NBAStanding) -> Bool {
        session.sport == .nfl && scope == "Overall" &&
            LabStandingsDivision.leaderIDs(session.standings.value ?? [], sport: .nfl).contains(row.id)
    }

    private func nflTableHeight(rowCount: Int) -> CGFloat? {
        guard compactNFL, let availableHeight, rowCount > 0 else { return nil }
        let count = scope == "Division" ? LabStandingsDivision.groups(session.standings.value ?? [], sport: .nfl, conference: conference).count : 1
        guard count > 0 else { return nil }
        // Share the viewport evenly across divisions, retaining readable rows on smaller screens.
        let height = (availableHeight - tablesOffset - CGFloat(count - 1) * 6) / CGFloat(count)
        return max(CGFloat(rowCount) * 25 + 28, height)
    }

    private func metric(_ row: NBAStanding, rows: [NBAStanding], divisionRanks: Bool) -> String {
        if (session.sport == .nba || session.sport == .nfl || session.sport == .mlb), divisionRanks, let leader = rows.first {
            return row.gamesBehindDivisionLeader(leader)
        }
        return session.sport.metric(row)
    }

    @ViewBuilder private func standingsTable(_ rows: [NBAStanding], divisionRanks: Bool = false, title: String = "TEAM") -> some View {
        if typeSize.isAccessibilitySize {
            if title != "TEAM" {
                Text(title).font(.headline).foregroundStyle(AppColor.amber)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("\(session.sport.key).division.\(title)")
            }
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                LabTeamLink(sport: session.sport, teamID: row.id) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("#\(divisionRanks ? index + 1 : row.rank) · \(session.sport.team(row.id)?.fullName ?? row.id)\(isDivisionLeader(row) ? " · D" : "")").font(.headline)
                            .accessibilityLabel("\(divisionRanks ? index + 1 : row.rank). \(session.sport.team(row.id)?.fullName ?? row.id)\(isDivisionLeader(row) ? ", division leader" : "")")
                        Text(session.sport.record(row)).font(.body)
                        Text("\(metric(row, rows: rows, divisionRanks: divisionRanks)) \(session.sport.standingsMetric) · \(row.streak)").font(.subheadline).foregroundStyle(AppColor.boneDim)
                    }.nbaPanel()
                        .accessibilityElement(children: .combine)
                }
                    .accessibilityIdentifier("\(session.sport.key).standing.\(row.id)")
            }
        } else {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(title)
                    .font(session.sport == .nfl && divisionRanks ? .system(size: 16, weight: .bold) : .caption2.bold())
                    .foregroundStyle(session.sport == .nfl && divisionRanks ? AppColor.amber : AppColor.boneDim)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("\(session.sport.key).division.\(title)")
                Text(session.sport == .nhl ? "W–L–OT" : session.sport == .nfl ? "W–L–T" : "W–L").frame(width: 75, alignment: session.sport == .nfl ? .trailing : .center)
                Text(session.sport.standingsMetric).frame(width: 38, alignment: session.sport == .nfl ? .trailing : .center)
                if !typeSize.isAccessibilitySize { Text("STRK").frame(width: 40) }
            }.font(compactNFL ? .system(size: 12, weight: .bold) : .caption2.bold()).foregroundStyle(AppColor.boneDim).padding(.horizontal, 8).padding(.vertical, compactNFL ? 4 : 6)
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                let rank = divisionRanks ? index + 1 : row.rank
                if session.sport == .nba, !divisionRanks, let title = row.nbaConferenceDividerTitle {
                    Text(title)
                        .font(.caption2.bold()).tracking(1).foregroundStyle(AppColor.boneMuted)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 3)
                        .background(AppColor.night)
                }
                LabTeamLink(sport: session.sport, teamID: row.id) {
                    HStack(spacing: 6) {
                        Text(String(rank)).font(compactNFL ? .system(size: 12).monospacedDigit() : .caption.monospacedDigit()).foregroundStyle(AppColor.boneDim).frame(width: 20)
                        (Text(session.sport.team(row.id)?.fullName ?? row.id) + Text(isDivisionLeader(row) ? " D" : "").font(.caption.bold()).foregroundStyle(AppColor.amber))
                            .font(compactNFL ? .system(size: 15, weight: row.id == session.team.id ? .bold : .regular) : .subheadline.weight(row.id == session.team.id ? .bold : .regular))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(session.sport.record(row)).frame(width: 75, alignment: session.sport == .nfl ? .trailing : .center)
                        Text(metric(row, rows: rows, divisionRanks: divisionRanks)).foregroundStyle(AppColor.boneDim).frame(width: 38, alignment: session.sport == .nfl ? .trailing : .center)
                        if !typeSize.isAccessibilitySize { Text(row.streak).foregroundStyle(row.streak.hasPrefix("W") ? AppColor.amber : AppColor.boneDim).frame(width: 40) }
                    }.font(compactNFL ? .system(size: 12).monospacedDigit() : .caption.monospacedDigit()).padding(.horizontal, 8).padding(.vertical, compactNFL ? 3 : 4)
                        .frame(maxHeight: compactNFL && availableHeight != nil ? .infinity : nil)
                        .background(row.id == session.team.id ? AppColor.amber.opacity(0.12) : .clear)
                        .overlay(alignment: .leading) { if row.id == session.team.id { Rectangle().fill(AppColor.amber).frame(width: 3) } }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(rank). \(session.sport.team(row.id)?.fullName ?? row.id), \(session.sport.record(row))\(isDivisionLeader(row) ? ", division leader" : ""), \(metric(row, rows: rows, divisionRanks: divisionRanks)) \(session.sport.standingsMetric), streak \(row.streak)")
                }
                    .frame(maxHeight: compactNFL && availableHeight != nil ? .infinity : nil)
                    .accessibilityIdentifier("\(session.sport.key).standing.\(row.id)")
                Divider().overlay(AppColor.rule)
            }
        }.frame(height: nflTableHeight(rowCount: rows.count)).background(AppColor.nightRaised)
        }
    }
}

struct NBAStatsView: View {
    let session: NBASession
    @State private var selectedPlayer: LabPlayerSelection?
    @State private var category = "pointsPerGame"
    private let choices = [("pointsPerGame", "Points"), ("reboundsPerGame", "Rebounds"), ("assistsPerGame", "Assists"), ("stealsPerGame", "Steals"), ("blocksPerGame", "Blocks"), ("fieldGoalPercentage", "FG %")]
    private var teamCategory: NBALeaderCategory? { session.teamLeaders.value?.categories.first { $0.id == category } }
    private var leagueCategory: NBALeaderCategory? { session.leagueLeaders.value?.categories.first { $0.id == category } }
    var body: some View {
        NBAHeading(eyebrow: session.teamLeaders.value?.season ?? "Season leaders", title: "Greatness, in context.")
            .sheet(item: $selectedPlayer) { LabPlayerProfileView(selection: $0, session: session) }
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(choices, id: \.0) { c in
                    Button(c.1) { category = c.0 }.font(.subheadline.bold()).padding(12)
                        .background(category == c.0 ? AppColor.amber : AppColor.nightRaised, in: Rectangle())
                        .foregroundStyle(category == c.0 ? AppColor.night : AppColor.bone)
                }
            }
        }
        NBASectionStatus(section: session.teamLeaders)
        if session.teamLeaders.value?.season == session.leagueLeaders.value?.season, let own = teamCategory?.leaders.first, let best = leagueCategory?.leaders.first {
            VStack(alignment: .leading, spacing: 18) {
                Text(teamCategory?.label ?? "Season leaders").font(.headline)
                leaderBar(own, label: "\(session.team.name) leader", max: max(own.value, best.value), color: AppColor.amber)
                leaderBar(best, label: "NBA leader", max: max(own.value, best.value), color: AppColor.steel)
                Text("Same-season averages from the provider. League lists use the provider’s qualification rules; team and league eligibility can differ.")
                    .font(.caption2).foregroundStyle(AppColor.boneDim)
            }.nbaPanel()
        }
        if let rows = teamCategory?.leaders, !rows.isEmpty {
            leaderTable(rows, title: "\(session.team.name) leaders", showTeam: false)
        }
        NBASectionStatus(section: session.leagueLeaders)
        if let rows = leagueCategory?.leaders, !rows.isEmpty {
            leaderTable(rows, title: "Across the NBA", showTeam: true)
        }
        Text("Team pulse").font(.title2.bold())
        NBASectionStatus(section: session.stats)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], spacing: 12) {
            ForEach(["avgPoints", "avgRebounds", "avgAssists", "fieldGoalPct", "threePointPct", "freeThrowPct"], id: \.self) { key in
                if let stat = session.stats.value?.first(where: { $0.id == key }) {
                    NBAFigure(value: stat.display + (key.contains("Pct") ? "%" : ""), label: stat.label).nbaPanel()
                }
            }
        }
        if let standing = session.standing, let rows = session.standings.value {
            VStack(alignment: .leading, spacing: 12) {
                Text("The scoring margin").font(.headline)
                Text(String(format: "%+.1f", standing.differential)).font(AppFont.numberExtraLarge).foregroundStyle(AppColor.amber)
                let rank = 1 + rows.filter { $0.differential > standing.differential + 0.0001 }.count
                Text("Points per game differential · tied rank #\(rank) of 30")
                    .font(.subheadline).foregroundStyle(AppColor.boneDim)
                Text("\(String(format: "%.1f", standing.pointsFor)) scored − \(String(format: "%.1f", standing.pointsAgainst)) allowed. Calculated from the standings feed; this is not pace-adjusted net rating.")
                    .font(.caption).foregroundStyle(AppColor.boneMuted)
            }.nbaPanel()
        }
    }
    private func playerName(_ player: NBALeader) -> some View {
        Button {
            selectedPlayer = LabPlayerSelection(row: .init(athleteID: player.id, teamID: player.teamID, name: player.name, stats: [:]), sport: session.sport)
        } label: { Text(player.name) }
        .buttonStyle(.plain)
        .accessibilityHint("Open player profile")
    }

    private func leaderBar(_ player: NBALeader, label: String, max: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label.uppercased()).font(.caption2.bold()).foregroundStyle(AppColor.boneDim)
            HStack { playerName(player).font(.subheadline.bold()); Spacer(); Text(player.display).font(.title2.bold()).monospacedDigit().foregroundStyle(color) }
            GeometryReader { geometry in
                Rectangle().fill(AppColor.night)
                Rectangle().fill(color).frame(width: geometry.size.width * CGFloat(max > 0 ? min(1, player.value / max) : 0))
            }.frame(height: 8).accessibilityHidden(true)
        }
    }
    private func leaderTable(_ rows: [NBALeader], title: String, showTeam: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                HStack(spacing: 10) {
                    Text(String(index + 1)).font(.caption.monospacedDigit()).foregroundStyle(AppColor.boneMuted).frame(width: 18)
                    if showTeam { LabTeamLogo(teamID: row.teamID, size: 28) }
                    playerName(row).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                    Text(row.display).font(.headline.monospacedDigit()).foregroundStyle(row.teamID == session.team.id ? AppColor.amber : AppColor.bone)
                }
                if index < rows.count - 1 { Divider() }
            }
        }.nbaPanel()
    }
}
