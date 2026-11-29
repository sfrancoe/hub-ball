import SwiftUI

struct LabPadHome: View {
    let session: NBASession
    let width: CGFloat
    let chooseTeam: () -> Void
    let openGame: (NBAGame) -> Void
    let openPlayer: (LabPlayerSelection) -> Void
    let navigate: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var side = LabLeaderSide.offense
    @State private var sort = ""
    @State private var ascending = false
    @State private var scheduleHeight: CGFloat = 0
    @ScaledMetric(relativeTo: .headline) private var resultHeight: CGFloat = 46
    @ScaledMetric(relativeTo: .caption2) private var minimumResultWidth: CGFloat = 82.8
    @ScaledMetric(relativeTo: .subheadline) private var teamRecordSize: CGFloat = 22.5
    @ScaledMetric(relativeTo: .caption) private var upcomingTileWidth: CGFloat = 64
    private let teamLogoSize: CGFloat = 40
    private let teamNameSpacing: CGFloat = 10
    private let winTileBackground = Color(hubHex: "#C89D57")
    private var palette: LabPadPalette { LabPadPalette() }
    private var finalGames: [NBAGame] { session.homeFinalGames }
    private var upcoming: [NBAGame] { session.homeUpcomingGames(limit: 6) }
    private var columns: [LabLeaderColumn] { session.sport.homeLeaderColumns(side) }
    private var sortKey: String {
        if !sort.isEmpty { return sort }
        if session.sport == .nhl { return side == .offense ? NHLPlayerStat.points.rawValue : NHLPlayerStat.wins.rawValue }
        if session.sport == .mlb { return side == .offense ? MLBPlayerStat.homeRuns.rawValue : MLBPlayerStat.pitchStrikeouts.rawValue }
        if session.sport == .nfl { return side == .offense ? NFLPlayerStat.passYards.leaderKey : NFLPlayerStat.tackles.leaderKey }
        return session.sport.leaderCategories[0].0
    }
    private var rows: [LabLeaderRow] { LabLeaderTable.homeRows(session.teamLeaders.value, sport: session.sport, sort: sortKey, ascending: ascending, side: side) }
    private let panelSpacing: CGFloat = 18
    private var showsScheduleBesideStandings: Bool { width >= 870 && !typeSize.usesExpandedReadingLayout }
    private var scheduleWidth: CGFloat { (width - panelSpacing) * 0.40 }
    private var standingsWidth: CGFloat { showsScheduleBesideStandings ? width - scheduleWidth - panelSpacing : width }
    private var standingsHeight: CGFloat {
        showsScheduleBesideStandings && typeSize <= .large && upcoming.count > 1 ? scheduleHeight : 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                masthead
                if !finalGames.isEmpty { recentResults }
            }
            let layout = showsScheduleBesideStandings
                ? AnyLayout(HStackLayout(alignment: .top, spacing: panelSpacing))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: panelSpacing))
            layout {
                schedule.frame(width: showsScheduleBesideStandings ? scheduleWidth : nil)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { scheduleHeight = $0 }
                standings
            }
            leaders
            LabPadHomeReading(session: session, width: width)
        }
        .foregroundStyle(palette.ink)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lab.pad.home")
    }

    private var masthead: some View {
        Group {
            if let standing = session.standing {
                let record = Text("\(session.sport.record(standing, omitZeroTies: true))  #\(standing.rank) in \(competitionName)")
                    .font(.system(size: teamRecordSize, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .accessibilityIdentifier("lab.pad.teamRecord")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) {
                        teamPicker.fixedSize(horizontal: true, vertical: false)
                        record.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        teamPicker
                        record.fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, teamLogoSize + teamNameSpacing)
                    }
                }
            } else {
                teamPicker
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var teamPicker: some View {
        Button(action: chooseTeam) {
            HStack(spacing: teamNameSpacing) {
                Image(session.team.logoAssetName).renderingMode(.original).resizable().scaledToFit()
                    .frame(width: teamLogoSize, height: teamLogoSize).accessibilityHidden(true)
                Text(session.team.fullName)
                    .font(.custom("BarlowCondensed-SemiBold", size: 38, relativeTo: .title))
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.down").font(.subheadline.weight(.semibold)).foregroundStyle(palette.accent)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Switch team")
        .accessibilityValue(session.team.fullName)
        .accessibilityHint("Opens the team menu")
        .accessibilityIdentifier("lab.pad.chooseTeam")
    }

    private var competitionName: String {
        switch session.team.conference {
        case "East": "the East"
        case "West": "the West"
        default: "the \(session.team.conference)"
        }
    }

    private var schedule: some View {
        let latest = finalGames.last
        let games = upcoming
        return VStack(alignment: .leading, spacing: 0) {
            LabPadHomePanelHeader(title: "Schedule", identifier: "lab.pad.homeSchedule.header")
            if let latest { lastGame(latest) }
            if let next = games.first {
                if latest != nil { scheduleDivider }
                LabPadGameCard(game: next, session: session,
                               verifiedLive: session.homeGameIsFresh(next), compact: true, open: { openGame(next) })
            } else if session.schedule.value != nil {
                if latest != nil { scheduleDivider }
                Text("No upcoming games").font(.headline).padding(12)
            }
            if games.count > 1 {
                scheduleDivider
                upcomingStrip(games.dropFirst())
            }
            LabPadSectionStatus(section: session.schedule).padding(.horizontal, 12)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .labPadHomePanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lab.pad.homeSchedule")
    }

    private var scheduleDivider: some View {
        Rectangle().fill(palette.line).frame(height: 1).accessibilityHidden(true)
    }

    private func upcomingStrip(_ games: ArraySlice<NBAGame>) -> some View {
        let row = HStack(spacing: 1) {
            ForEach(games) { game in upcomingTile(game) }
        }
        .background(palette.line)
        return ViewThatFits(in: .horizontal) {
            row
            ScrollView(.horizontal) { row }
        }
    }

    private func upcomingTile(_ game: NBAGame) -> some View {
        let opponent = game.opponent(session.team.id)
        let isHome = game.home.teamID == session.team.id
        let isLive = game.isLive && session.homeGameIsFresh(game)
        let day = game.date.formatted(.dateTime.month(.abbreviated).day())
        let time = game.date.formatted(date: .omitted, time: .shortened)
        return Button { openGame(game) } label: {
            VStack(spacing: 4) {
                Text(day).font(.caption.weight(.semibold))
                    .foregroundStyle(palette.secondary)
                Text("\(isHome ? "vs" : "at") \(opponent.abbreviation)").font(.subheadline.bold())
                Text(isLive ? score(game) : time).font(.caption2.monospacedDigit())
                    .foregroundStyle(isLive ? palette.accent : palette.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, 4)
            .padding(.vertical, 9)
            .frame(minWidth: upcomingTileWidth, maxWidth: .infinity)
            .background(palette.panel)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(isHome ? "Home against" : "At") \(opponent.name), \(day), \(isLive ? "Live, \(score(game))" : time)")
        .accessibilityIdentifier("\(session.sport.key).pad.game.\(game.id)")
    }

    private var standings: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let rows = session.standings.value {
                LabPadHomeStandings(sport: session.sport, selected: session.team, rows: rows,
                                    width: standingsWidth, minimumHeight: standingsHeight) {
                    navigate("standings")
                }
            }
            LabPadSectionStatus(section: session.standings)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var recentResults: some View {
        let limit = 10
        let spacing: CGFloat = 6
        let proportionalWidth = (width - CGFloat(limit - 1) * spacing) / CGFloat(limit) * 0.92
        let tileWidth = min(width, max(minimumResultWidth, proportionalWidth))
        let count = min(limit, max(1, Int((width + spacing) / (tileWidth + spacing))))
        let recent = Array(finalGames.suffix(count))
        return HStack(spacing: spacing) {
            ForEach(recent) { game in
                resultTile(game).frame(width: tileWidth)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recent results")
        .accessibilityValue(resultsSummary(recent))
        .accessibilityIdentifier("lab.pad.recentResults")
    }

    private func resultsSummary(_ games: [NBAGame]) -> String {
        let wins = games.count { $0.won(session.team.id) == true }
        let losses = games.count { $0.won(session.team.id) == false }
        let ties = games.count - wins - losses
        return ties > 0 ? "\(wins) wins, \(losses) losses, \(ties) ties" : "\(wins) wins, \(losses) losses"
    }

    private func resultTile(_ game: NBAGame) -> some View {
        let won = game.won(session.team.id) == true
        let opponent = game.opponent(session.team.id)
        let gameScore = score(game)
        return Button { openGame(game) } label: {
            VStack(spacing: 2) {
                Text(session.sport.result(game, team: session.team.id)).font(.headline.bold())
                Group {
                    if typeSize.usesExpandedReadingLayout {
                        ViewThatFits(in: .horizontal) {
                            Text("\(opponent.abbreviation) \(gameScore)").fixedSize(horizontal: true, vertical: false)
                            VStack(spacing: 0) {
                                Text(opponent.abbreviation)
                                Text(gameScore)
                            }
                        }
                    } else {
                        Text("\(opponent.abbreviation) \(gameScore)").minimumScaleFactor(0.65)
                    }
                }
                .font(.caption2.weight(.semibold).monospacedDigit())
            }
            .foregroundStyle(won ? AppColor.night : AppColor.bone)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 3)
            .frame(maxWidth: .infinity, minHeight: resultHeight)
            .background(won ? winTileBackground : AppColor.nightCell, in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(session.sport.result(game, team: session.team.id)) against \(opponent.name), \(game.date.formatted(date: .abbreviated, time: .omitted))")
        .accessibilityValue("Score \(gameScore)")
        .accessibilityIdentifier("\(session.sport.key).pad.recentGame.\(game.id)")
    }

    private var leaders: some View {
        VStack(alignment: .leading, spacing: 0) {
            leadersHeader
            if session.sport == .mlb {
                leaderGroupPicker.frame(maxWidth: 440).padding(.horizontal, 12).padding(.vertical, 8)
            }
            LabPadSectionStatus(section: session.teamLeaders).padding(.horizontal, 12)
            if !rows.isEmpty {
                LabPadStatTable(rows: rows, columns: columns, width: width, sort: sortKey, ascending: ascending,
                                sport: session.sport, prefix: "homeLeaders", visibleRows: 5, onSort: { key in
                    if sortKey == key { ascending.toggle() } else { sort = key; ascending = key == "name" }
                }, openPlayer: openPlayer, drawsPanel: false)
            } else if session.teamLeaders.value != nil {
                Text("No player statistics available.").foregroundStyle(palette.secondary).padding(12)
            }
        }
        .labPadHomePanel()
        .onChange(of: side) { _, _ in sort = ""; ascending = false }
    }

    private var leadersHeader: some View {
        let showsInlinePicker = session.sport == .nfl || session.sport == .nhl
        let title = Text("Team Leaders").accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("lab.pad.home.leaders.header")
        let link = Button("All players & stats", systemImage: "arrow.right") { navigate("stats") }
            .buttonStyle(.plain).font(.subheadline)
            .accessibilityIdentifier("lab.pad.home.leaders.allPlayers")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                title.fixedSize()
                Spacer(minLength: 0)
                if showsInlinePicker {
                    leaderGroupPicker.frame(minWidth: 180, maxWidth: 280)
                    Spacer(minLength: 0)
                }
                link.fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                title
                if showsInlinePicker { leaderGroupPicker }
                link
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .labPadHomeHeader()
    }

    private var leaderGroupPicker: some View {
        let labels = switch session.sport {
        case .nhl: ("Skaters", "Goalies")
        case .mlb: ("Batting", "Pitching")
        default: ("Offense", "Defense")
        }
        return Picker("Player group", selection: $side) {
            Text(labels.0).tag(LabLeaderSide.offense)
            Text(labels.1).tag(LabLeaderSide.defense)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("lab.pad.home.leaders.group")
    }

    private func lastGame(_ game: NBAGame) -> some View {
        let isNFL = session.sport == .nfl
        let monthAndDay = Date.FormatStyle.dateTime.month(.abbreviated).day()
        let dateFormat = isNFL ? monthAndDay : monthAndDay.weekday(.abbreviated)
        let outcome = switch session.sport.result(game, team: session.team.id) {
        case "W": "Won"
        case "T": "Tied"
        case "OTL": game.status.contains("SO") ? "Lost (SO)" : "Lost (OT)"
        default: "Lost"
        }
        let opponent = game.opponent(session.team.id)
        let city = session.sport.team(opponent.teamID)?.city ?? opponent.abbreviation
        let heading = Text(game.date, format: dateFormat).font(.headline)
        let result = Text(city.isEmpty ? outcome : "\(outcome) · \(city)").font(.subheadline)
        let summary = Text("\(heading) · \(result)").accessibilityAddTraits(.isHeader)
        let finalScore = Text(score(game)).font(.headline.monospacedDigit())
        let scoreRow = HStack(alignment: .firstTextBaseline, spacing: 8) {
            summary.lineLimit(1).minimumScaleFactor(0.8)
                .fixedSize(horizontal: typeSize.usesExpandedReadingLayout, vertical: true)
            Spacer(minLength: 0)
            finalScore.fixedSize()
        }
        let highlights = lastGameStats(game)
        return Button { openGame(game) } label: {
            VStack(alignment: .leading, spacing: 5) {
                if typeSize.usesExpandedReadingLayout {
                    ViewThatFits(in: .horizontal) {
                        scoreRow
                        VStack(alignment: .leading, spacing: 4) {
                            summary.fixedSize(horizontal: false, vertical: true)
                            finalScore.frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                } else {
                    scoreRow
                }
                if !isNFL, !game.broadcast.isEmpty {
                    Text(game.broadcast).font(.caption).foregroundStyle(palette.secondary)
                }
                ForEach(highlights.indices, id: \.self) { index in
                    let line = highlights[index]
                    Text(line).font(.subheadline).foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("lab.pad.latestGame")
        .task(id: "\(session.team.id):\(game.id)") { await session.loadHomeBox(game.id) }
    }

    private func lastGameStats(_ game: NBAGame) -> [String] {
        guard let box = session.box(game.id).value, box.game.id == game.id, box.game.isFinal,
              let team = box.teams.first(where: { $0.id == session.team.id }) else { return [] }
        let groups: [PlayerStatGroup]
        let teamKeys: [String]
        switch session.sport {
        case .nfl:
            groups = [(["PASS"], [("C/ATT", ""), ("PASS", " pass yds"), ("P TD", " pass TD")], 1),
                      (["RUSH"], [("RUSH", " rush yds"), ("R TD", " rush TD")], 1),
                      (["REC"], [("CATCH", " rec"), ("REC", " rec yds"), ("C TD", " rec TD")], 1),
                      (["TKL", "SACK", "INT"], [("TKL", " tkl"), ("SACK", " sacks"), ("INT", " int")], 3)]
            teamKeys = ["rushing_yards", "turnovers"]
        case .nba:
            groups = [(["PTS", "REB", "AST"], [("PTS", " pts"), ("REB", " reb"), ("AST", " ast")], 3)]
            teamKeys = []
        case .mlb:
            let batting: PlayerStatGroup = (["bat-H", "bat-HR", "bat-RBI", "bat-BB"],
                                            [("bat-H", " H"), ("bat-HR", " HR"), ("bat-RBI", " RBI"), ("bat-BB", " BB")], 2)
            groups = [batting, (["pitch-IP"], [("pitch-IP", " IP"), ("pitch-SO", " K"), ("pitch-ER", " ER")], 1), batting]
            teamKeys = ["hits", "errors"]
        case .nhl:
            groups = [(["PTS", "G", "A", "SOG"], [("G", " G"), ("A", " A"), ("SOG", " SOG")], 3),
                      (["SV"], [("SV", " saves"), ("GA", " GA")], 1)]
            teamKeys = ["shots"]
        }
        var highlights = playerHighlights(team.players, groups: groups)
        if let summary = teamHighlights(team, keys: teamKeys) { highlights.append(summary) }
        return highlights
    }

    private typealias PlayerStatGroup = (rankBy: [String], fields: [(String, String)], count: Int)

    private func playerHighlights(_ players: [NBAPlayerLine], groups: [PlayerStatGroup]) -> [String] {
        var selected = Set<String>()
        var lines: [String] = []
        for group in groups {
            let count = min(group.count, 3 - lines.count)
            guard count > 0 else { break }
            let ranked = players.compactMap { player -> (line: String, id: String, values: [Double])? in
                guard !player.didNotPlay, !selected.contains(player.id) else { return nil }
                let values = group.rankBy.map { key in
                    let raw = player.stats[key]?.replacingOccurrences(of: ",", with: "") ?? ""
                    let number = Double(raw) ?? 0
                    return number.isFinite ? number : 0
                }
                guard values.contains(where: { $0 > 0 }) else { return nil }
                let fields = group.fields.compactMap { key, suffix -> String? in
                    guard let value = player.stats[key], !value.isEmpty, value != "—" else { return nil }
                    return value + suffix
                }
                guard !fields.isEmpty else { return nil }
                return (([player.name] + fields).joined(separator: " · "), player.id, values)
            }.sorted { lhs, rhs in
                if lhs.values == rhs.values { return lhs.line < rhs.line }
                return rhs.values.lexicographicallyPrecedes(lhs.values)
            }
            for player in ranked.prefix(count) {
                selected.insert(player.id)
                lines.append(player.line)
            }
        }
        return lines
    }

    private func teamHighlights(_ team: NBABoxTeam, keys: [String]) -> String? {
        let values = keys.compactMap { key -> String? in
            guard let stat = team.stats.first(where: { $0.id == key }), !stat.display.isEmpty, stat.display != "—" else { return nil }
            return "\(stat.label) \(stat.display)"
        }
        return values.isEmpty ? nil : values.joined(separator: " · ")
    }

    private func score(_ game: NBAGame) -> String { "\(game.side(session.team.id).score.map(String.init) ?? "—")–\(game.opponent(session.team.id).score.map(String.init) ?? "—")" }
}

struct LabPadGameCard: View {
    let game: NBAGame
    let session: NBASession
    var title = ""
    var verifiedLive = false
    var compact = false
    let open: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    private var palette: LabPadPalette { LabPadPalette() }
    private var showsScore: Bool { game.isFinal || verifiedLive && game.isLive }
    private var scoreline: String { "\(game.away.score.map(String.init) ?? "—")–\(game.home.score.map(String.init) ?? "—")" }

    @ViewBuilder
    var body: some View {
        if compact {
            compactCard.padding(.horizontal, 12).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("lab.pad.featuredGame")
        } else {
            standardCard.labPadPanel(padding: 16)
        }
    }

    private var standardCard: some View {
        VStack(spacing: 12) {
            cardHeader
            let lineup = typeSize.usesExpandedReadingLayout
                ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
            lineup {
                side(game.away)
                Text("at").font(.caption).foregroundStyle(palette.secondary)
                side(game.home)
            }
            .padding(.top, 6)

            VStack(spacing: 4) {
                if showsScore {
                    Text(scoreline)
                        .font(.title.bold().monospacedDigit())
                    Text(game.status).font(.caption).foregroundStyle(palette.secondary)
                } else {
                    Text(game.date, style: .time).font(.title2.bold().monospacedDigit())
                }
                if !game.venue.isEmpty {
                    Text(game.venue).font(.subheadline).foregroundStyle(palette.secondary).multilineTextAlignment(.center)
                }
                if !game.broadcast.isEmpty {
                    Text(game.broadcast).font(.caption.weight(.medium)).foregroundStyle(palette.secondary)
                }
            }
            Button(action: open) {
                HStack { Text("Game details"); Spacer(); Image(systemName: "arrow.right") }
                    .font(.subheadline.weight(.semibold)).padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(palette.raised, in: RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(palette.accent).accessibilityIdentifier("lab.pad.gameDetails")
        }
    }

    private var compactCard: some View {
        VStack(alignment: .leading, spacing: 2) {
            let dateFormat = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
            Text(game.date, format: dateFormat)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { matchupWithNetwork.fixedSize(horizontal: true, vertical: false); Spacer(minLength: 0); compactDetails }
                VStack(alignment: .leading, spacing: 4) { matchupWithNetwork; compactDetails }
            }
            if !game.venue.isEmpty { compactLocation(game.venue) }
        }
    }

    @ViewBuilder private var matchupWithNetwork: some View {
        if game.broadcast.isEmpty {
            compactMatchup
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) { compactMatchup; compactLocation("· \(game.broadcast)") }
                VStack(alignment: .leading, spacing: 2) { compactMatchup; compactLocation(game.broadcast) }
            }
        }
    }

    private func compactLocation(_ location: String) -> some View {
        Text(location).font(.caption).foregroundStyle(palette.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var cardHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack { heading; Spacer(minLength: 8); gameDate }
            VStack(alignment: .leading, spacing: 4) { heading; gameDate }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var compactMatchup: some View {
        let layout = typeSize.usesExpandedReadingLayout
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            side(game.away, compact: true)
            Text("at").font(.caption).foregroundStyle(palette.secondary)
            side(game.home, compact: true)
        }
    }

    private var compactDetails: some View {
        Button(action: open) {
            HStack(spacing: 7) {
                VStack(alignment: .trailing, spacing: 1) {
                    if showsScore {
                        Text(scoreline).font(.headline.monospacedDigit())
                        Text(game.status).font(.caption).foregroundStyle(palette.secondary)
                    } else {
                        Text(game.date, style: .time).font(.headline.monospacedDigit())
                    }
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 44)
            .background(palette.raised, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.accent)
        .accessibilityHint("Opens game details")
        .accessibilityIdentifier("lab.pad.gameDetails")
    }

    private var heading: some View { Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader) }
    private var gameDate: some View {
        Text(game.date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
            .font(.subheadline).foregroundStyle(palette.secondary)
    }

    private func side(_ side: NBASide, compact: Bool = false) -> some View {
        let logo: CGFloat = compact ? 26 : 48
        let layout = compact ? AnyLayout(HStackLayout(spacing: 4)) : AnyLayout(VStackLayout(spacing: 6))
        return LabTeamLink(sport: session.sport, teamID: side.teamID) {
            layout {
                if let team = session.sport.team(side.teamID) {
                    Image(team.logoAssetName).resizable().scaledToFit().frame(width: logo, height: logo).accessibilityHidden(true)
                }
                Text(session.sport.team(side.teamID)?.name ?? side.name)
                    .font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
            }.frame(maxWidth: compact ? nil : .infinity, minHeight: 44).contentShape(Rectangle())
        }
    }
}

struct LabPadGameRow: View {
    let game: NBAGame
    let session: NBASession
    let open: () -> Void
    var body: some View {
        let palette = LabPadPalette()
        Button(action: open) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { date; opponent; Spacer(minLength: 8); details }
                VStack(alignment: .leading, spacing: 10) { HStack(spacing: 14) { date; opponent }; details }
            }.padding(.horizontal, 7).padding(.vertical, 5).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(palette.ink)
            .accessibilityIdentifier("\(session.sport.key).pad.game.\(game.id)")
            .overlay(alignment: .bottom) { palette.line.frame(height: 0.5) }
    }
    private var date: some View {
        VStack(spacing: 0) {
            Text(game.date, format: .dateTime.weekday(.abbreviated)).font(.caption)
            Text(game.date, format: .dateTime.day()).font(.title3.bold().monospacedDigit())
        }.frame(minWidth: 38)
    }
    private var opponent: some View {
        HStack(spacing: 8) {
            if let team = session.sport.team(game.opponent(session.team.id).teamID),
               [game.home.teamID, game.away.teamID].contains(session.team.id) {
                Image(team.logoAssetName).resizable().scaledToFit().frame(width: 24, height: 24).accessibilityHidden(true)
            }
            Text(matchup).font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
        }
    }
    private var matchup: String {
        if game.home.teamID == session.team.id || game.away.teamID == session.team.id {
            return "\(game.home.teamID == session.team.id ? "vs" : "at") \(session.sport.team(game.opponent(session.team.id).teamID)?.name ?? game.opponent(session.team.id).name)"
        }
        return "\(session.sport.team(game.away.teamID)?.name ?? game.away.name) at \(session.sport.team(game.home.teamID)?.name ?? game.home.name)"
    }
    @ViewBuilder private var details: some View {
        if game.isFinal || game.isLive {
            VStack(alignment: .trailing, spacing: 4) {
                Text("\(game.away.abbreviation) \(game.away.score.map(String.init) ?? "—") · \(game.home.abbreviation) \(game.home.score.map(String.init) ?? "—")")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                Text(game.status).font(.caption)
            }.fixedSize(horizontal: false, vertical: true)
        }
        else { Text(game.date, style: .time).font(.subheadline.monospacedDigit()).fixedSize() }
    }
}
