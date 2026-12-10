import SwiftUI

private let homeGameDateFormat = Date.FormatStyle.dateTime.month(.abbreviated).day()

private func homeGameDateHeading(_ date: Date) -> Text {
    Text(date, format: homeGameDateFormat).font(.headline)
}

struct LabPadHome: View {
    let session: NBASession
    let width: CGFloat
    let teamPicker: LabPadTeamPicker
    let openGame: (NBAGame) -> Void
    let openPlayer: (LabPlayerSelection) -> Void
    let navigate: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var side = LabLeaderSide.offense
    @State private var sort = ""
    @State private var ascending = false
    @ScaledMetric(relativeTo: .body) private var gamesHeight: CGFloat = 405
    @ScaledMetric(relativeTo: .headline) private var resultHeight: CGFloat = 46
    @ScaledMetric(relativeTo: .caption2) private var minimumResultWidth: CGFloat = 82.8
    @ScaledMetric(relativeTo: .subheadline) private var teamRecordSize: CGFloat = 19
    @ScaledMetric(relativeTo: .caption) private var upcomingTileWidth: CGFloat = 64
    private let teamLogoSize: CGFloat = 30
    private let teamNameSpacing: CGFloat = 10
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
    @ScaledMetric(relativeTo: .caption) private var minimumGamesWidth: CGFloat = 300
    @ScaledMetric(relativeTo: .caption) private var minimumStandingsWidth: CGFloat = 265
    private var panelSpacing: CGFloat { HubBallTheme.gridSpacing }
    private var scheduleWidth: CGFloat { (width - panelSpacing) * 0.57 }
    private var showsScheduleBesideStandings: Bool {
        scheduleWidth >= minimumGamesWidth
            && width - panelSpacing - scheduleWidth >= minimumStandingsWidth
            && !typeSize.usesExpandedReadingLayout
    }
    private var compactDashboard: Bool { showsScheduleBesideStandings && width < 870 }
    private var standingsWidth: CGFloat { showsScheduleBesideStandings ? width - scheduleWidth - panelSpacing : width }
    private var narrowGamesCard: Bool { showsScheduleBesideStandings && scheduleWidth < 400 }

    var body: some View {
        VStack(alignment: .leading, spacing: HubBallTheme.gridSpacing) {
            VStack(alignment: .leading, spacing: 8) {
                masthead
                recentResults.frame(minHeight: resultHeight)
                    .accessibilityHidden(finalGames.isEmpty)
            }
            let layout = showsScheduleBesideStandings
                ? AnyLayout(HStackLayout(alignment: .top, spacing: panelSpacing))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: panelSpacing))
            layout {
                schedule.frame(width: showsScheduleBesideStandings ? scheduleWidth : nil)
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
        let stacked = width < 730 || typeSize.usesExpandedReadingLayout
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                             : AnyLayout(HStackLayout(spacing: 14))
        return layout {
            teamPicker
            Text(session.standing.map { "\(session.sport.record($0, omitZeroTies: true))  #\($0.rank) in \(competitionName)" } ?? " ")
                .font(.system(size: teamRecordSize, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.leading, stacked ? teamLogoSize + teamNameSpacing : 0)
                .accessibilityHidden(session.standing == nil)
                .accessibilityIdentifier("lab.pad.teamRecord")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
        return ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                if let latest { lastGame(latest) }
                if let next = games.first {
                    if latest != nil { scheduleDivider }
                    LabPadGameCard(game: next, session: session,
                                   verifiedLive: session.homeGameIsFresh(next), compact: true, narrowCard: narrowGamesCard, open: { openGame(next) })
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
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: gamesHeight, alignment: .top)
        .hubBallGlassCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lab.pad.homeSchedule")
    }

    private var scheduleDivider: some View {
        Rectangle().fill(palette.line).frame(height: 1).accessibilityHidden(true)
    }

    private func upcomingStrip(_ games: ArraySlice<NBAGame>) -> some View {
        let row = HStack(spacing: 0) {
            ForEach(games) { game in
                if game.id != games.first?.id {
                    Rectangle().fill(HubBallTheme.subtleDivider).frame(width: 1)
                        .accessibilityHidden(true)
                }
                upcomingTile(game)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        return ViewThatFits(in: .horizontal) {
            row
            ScrollView(.horizontal) { row }
        }
    }

    private func upcomingTile(_ game: NBAGame) -> some View {
        let opponent = game.opponent(session.team.id)
        let isHome = game.home.teamID == session.team.id
        let isLive = game.isLive && session.homeGameIsFresh(game)
        let day = game.date.formatted(homeGameDateFormat)
        let time = game.date.formatted(date: .omitted, time: .shortened)
        let liveDetail: String = {
            let status = game.status.trimmingCharacters(in: .whitespacesAndNewlines)
            guard session.sport == .nba, !status.isEmpty, status.caseInsensitiveCompare("Live") != .orderedSame else {
                return score(game)
            }
            return "\(score(game)) · \(status)"
        }()
        return Button { openGame(game) } label: {
            VStack(spacing: 4) {
                Text(day).font(.caption.weight(.semibold))
                    .foregroundStyle(palette.secondary)
                Text("\(isHome ? "vs" : "at") \(opponent.abbreviation)").font(.subheadline.bold())
                Text(isLive ? liveDetail : time).font(.caption2.monospacedDigit())
                    .foregroundStyle(isLive ? palette.accent : palette.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, 4)
            .padding(.vertical, 9)
            .frame(minWidth: upcomingTileWidth, maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(isHome ? "Home against" : "At") \(opponent.name), \(day), \(isLive ? "Live, \(liveDetail)" : time)")
        .accessibilityIdentifier("\(session.sport.key).pad.game.\(game.id)")
    }

    private var standings: some View {
        LabPadHomeStandings(sport: session.sport, selected: session.team, section: session.standings,
                            width: standingsWidth) {
            navigate("standings")
        }
        .frame(height: gamesHeight)
    }

    private var recentResults: some View {
        let limit = 10
        let spacing: CGFloat = 6
        let proportionalWidth = (width - CGFloat(limit - 1) * spacing) / CGFloat(limit) * 0.92
        let tileWidth = min(width, max(compactDashboard ? minimumResultWidth * 0.82 : minimumResultWidth, proportionalWidth))
        let recent = Array(finalGames.suffix(limit))
        let tiles = HStack(spacing: spacing) {
            ForEach(recent) { game in
                resultTile(game).frame(width: tileWidth)
            }
        }
        return ViewThatFits(in: .horizontal) {
            tiles.fixedSize(horizontal: true, vertical: false)
            ScrollView(.horizontal) { tiles }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .defaultScrollAnchor(.trailing)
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

    private func resultColor(_ result: String) -> Color {
        switch result {
        case "W": HubBallTheme.winText
        case "L", "OTL": Color(hubHex: "#FFA3A3")
        default: HubBallTheme.lossText
        }
    }

    private func resultTile(_ game: NBAGame) -> some View {
        let result = session.sport.result(game, team: session.team.id)
        let won = result == "W"
        let opponent = game.opponent(session.team.id)
        let gameScore = score(game)
        return Button { openGame(game) } label: {
            VStack(spacing: 2) {
                Text(result).font(.subheadline.bold())
                    .foregroundStyle(resultColor(result))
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
            .foregroundStyle(won ? Color.white.opacity(0.92) : palette.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 3)
            .frame(maxWidth: .infinity, minHeight: resultHeight)
            .background(won ? HubBallTheme.winBackground : HubBallTheme.lossBackground,
                        in: RoundedRectangle(cornerRadius: HubBallTheme.pillCornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: HubBallTheme.pillCornerRadius, style: .continuous)
                    .strokeBorder(won ? HubBallTheme.winBorder : HubBallTheme.lossBorder)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(result) against \(opponent.name), \(game.date.formatted(date: .abbreviated, time: .omitted))")
        .accessibilityValue("Score \(gameScore)")
        .accessibilityIdentifier("\(session.sport.key).pad.recentGame.\(game.id)")
    }

    private var leaders: some View {
        VStack(alignment: .leading, spacing: 0) {
            leadersHeader
            let players = rows
            LabPadStatTable(rows: players, columns: columns, width: width, sort: sortKey, ascending: ascending,
                            sport: session.sport, prefix: "homeLeaders", onSort: { key in
                if sortKey == key { ascending.toggle() } else { sort = key; ascending = key == "name" }
            }, openPlayer: openPlayer, isHomePreview: true)
            .opacity(players.isEmpty ? 0 : 1)
            .accessibilityHidden(players.isEmpty)
            .overlay(alignment: players.isEmpty ? .topLeading : .bottomLeading) {
                VStack(alignment: .leading) {
                    LabPadSectionStatus(section: session.teamLeaders)
                    if players.isEmpty && session.teamLeaders.value != nil {
                        Text("No player statistics available.").foregroundStyle(palette.secondary).padding(.vertical, 12)
                    }
                }
                .padding(.horizontal, 12)
                .background(palette.panel)
            }
        }
        .hubBallGlassCard()
        .onChange(of: side) { _, _ in sort = ""; ascending = false }
    }

    private var leadersHeader: some View {
        let picker = leaderGroupPicker
            .opacity(session.sport == .nba ? 0 : 1)
            .allowsHitTesting(session.sport != .nba)
            .accessibilityHidden(session.sport == .nba)
        let title = Text("Team Leaders").accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("lab.pad.home.leaders.header")
        let link = Button("All players & stats", systemImage: "arrow.right") { navigate("stats") }
            .buttonStyle(.plain).font(.footnote.weight(.medium)).foregroundStyle(palette.accent)
            .accessibilityIdentifier("lab.pad.home.leaders.allPlayers")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                title.fixedSize()
                Spacer(minLength: 0)
                picker.frame(minWidth: 180, maxWidth: 280)
                Spacer(minLength: 0)
                link.fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                title
                picker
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
        let gameResult = session.sport.result(game, team: session.team.id)
        let outcome = switch gameResult {
        case "W": "Won"
        case "T": "Tied"
        case "OTL": game.status.contains("SO") ? "Lost (SO)" : "Lost (OT)"
        default: "Lost"
        }
        let opponent = game.opponent(session.team.id)
        let city = session.sport.team(opponent.teamID)?.city ?? opponent.abbreviation
        let heading = homeGameDateHeading(game.date)
        let result = Text(outcome).font(.subheadline.weight(.semibold))
            .foregroundStyle(resultColor(gameResult))
        let opponentPrefix = gameResult == "T" ? " with " : " vs "
        let location = Text(city.isEmpty ? "" : opponentPrefix + city).font(.subheadline).foregroundStyle(palette.secondary)
        let summary = Text("\(heading) \(result)\(location)").accessibilityAddTraits(.isHeader)
        let finalScore = Text(score(game)).font(.headline.bold().monospacedDigit())
        let scoreRow = HStack(alignment: .firstTextBaseline, spacing: 8) {
            summary.fixedSize(horizontal: typeSize.usesExpandedReadingLayout, vertical: true)
            Spacer(minLength: 0)
            finalScore.fixedSize()
        }
        let tables = LabLastGameTable.summary(game: game, box: session.box(game.id).value, team: session.team)
        return VStack(alignment: .leading, spacing: 5) {
                Button { openGame(game) } label: {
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
                }
                .buttonStyle(.plain)
                if !isNFL, !game.broadcast.isEmpty {
                    Text(game.broadcast).font(.caption).foregroundStyle(palette.secondary)
                }
                let tableWidth = (showsScheduleBesideStandings ? scheduleWidth : width) - 24
                let tableLayout = tableWidth >= (session.sport == .nba || isNFL ? 940 : 640) && tables.count == 2 && !typeSize.usesExpandedReadingLayout
                    ? AnyLayout(HStackLayout(alignment: .top, spacing: 8))
                    : AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                tableLayout {
                    ForEach(tables, id: \.title) { table in
                        LabLastGameTableView(table: table, narrowCard: narrowGamesCard) { id, name in
                            openPlayer(LabPlayerSelection(row: .init(athleteID: id, teamID: session.team.id, name: name, stats: [:]), sport: session.sport))
                        }
                    }
                }
                .frame(width: isNFL ? max(0, tableWidth) : nil, alignment: .leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        .accessibilityIdentifier("lab.pad.latestGame")
        .task(id: "\(session.team.id):\(game.id)") { await session.loadHomeBox(game.id) }
    }

    private func score(_ game: NBAGame) -> String { "\(game.side(session.team.id).score.map(String.init) ?? "—")–\(game.opponent(session.team.id).score.map(String.init) ?? "—")" }
}

struct LabPadGameCard: View {
    let game: NBAGame
    let session: NBASession
    var title = ""
    var verifiedLive = false
    var compact = false
    var narrowCard = false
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
                    if !game.status.isEmpty {
                        Text(game.status).font(.caption).monospacedDigit().foregroundStyle(palette.secondary)
                    }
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
        let location = [game.venue, game.broadcast].filter { !$0.isEmpty }.joined(separator: " · ")
        return ViewThatFits(in: .horizontal) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    datedMatchup()
                    Spacer(minLength: 0)
                    compactDetails.fixedSize()
                }
                if !location.isEmpty { compactLocation(location) }
            }
            VStack(alignment: .leading, spacing: 2) {
                ViewThatFits(in: .horizontal) {
                    datedMatchup()
                    datedMatchup(abbreviated: true)
                    ScrollView(.horizontal) { datedMatchup(abbreviated: true) }
                        .scrollBounceBehavior(.basedOnSize)
                }
                HStack(spacing: 8) {
                    if !location.isEmpty { compactLocation(location) }
                    Spacer(minLength: 0)
                    compactDetails
                }
            }
        }
    }

    private func datedMatchup(abbreviated: Bool = false) -> some View {
        return HStack(spacing: narrowCard ? 4 : 6) {
            homeGameDateHeading(game.date)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("lab.pad.featuredGame.date")
            side(game.away, compact: true, abbreviated: abbreviated)
            Text("at").font(.caption).foregroundStyle(palette.secondary)
            side(game.home, compact: true, abbreviated: abbreviated)
        }
        .fixedSize(horizontal: true, vertical: false)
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

    private var compactDetails: some View {
        Button(action: open) {
            HStack(spacing: 7) {
                VStack(alignment: .trailing, spacing: 1) {
                    if game.isLive {
                        HStack(spacing: 5) {
                            if verifiedLive { HomeLiveLabel().font(.caption.bold()) }
                            else { Text("Saved score").font(.caption) }
                            Text(scoreline).font(.headline.monospacedDigit())
                        }
                        if !game.status.isEmpty {
                            Text(game.status).font(.caption).monospacedDigit().foregroundStyle(palette.secondary)
                        }
                    } else {
                        Text(game.date, style: .time).font(.headline.monospacedDigit())
                        if game.awaitsScore(at: .now) {
                            Text("Awaiting update").font(.caption).foregroundStyle(palette.secondary)
                        }
                    }
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 44)
            .background(game.isLive ? palette.raised : Color.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(game.isLive ? HubBallTheme.cardBorder : Color.orange.opacity(0.35))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.ink)
        .accessibilityHint("Opens game details")
        .accessibilityIdentifier("lab.pad.gameDetails")
    }

    private var heading: some View { Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader) }
    private var gameDate: some View {
        Text(game.date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
            .font(.subheadline).foregroundStyle(palette.secondary)
    }

    private func side(_ side: NBASide, compact: Bool = false, abbreviated: Bool = false) -> some View {
        let team = session.sport.team(side.teamID)
        let name = team?.name ?? side.name
        let abbreviation = team?.abbreviation ?? side.abbreviation
        let logo: CGFloat = narrowCard ? 20 : compact ? 26 : 48
        let layout = compact ? AnyLayout(HStackLayout(spacing: narrowCard ? 2 : 4)) : AnyLayout(VStackLayout(spacing: 6))
        return LabTeamLink(sport: session.sport, teamID: side.teamID,
                           gameAction: session.sport == .nfl ? open : nil) {
            layout {
                if let team {
                    Image(team.logoAssetName).resizable().scaledToFit().frame(width: logo, height: logo).accessibilityHidden(true)
                }
                Text(abbreviated && !abbreviation.isEmpty ? abbreviation : name)
                    .accessibilityLabel(name)
                    .font((narrowCard ? Font.caption : .subheadline).weight(.semibold)).multilineTextAlignment(.center)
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
                Text(game.status).font(.caption).monospacedDigit()
                    .foregroundStyle(game.isLive ? LabPadPalette().accent : LabPadPalette().secondary)
            }.fixedSize(horizontal: false, vertical: true)
        }
        else { Text(game.date, style: .time).font(.subheadline.monospacedDigit()).fixedSize() }
    }
}
