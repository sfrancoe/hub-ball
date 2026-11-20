import SwiftUI

struct LabPadHome: View {
    let session: NBASession
    let width: CGFloat
    let openGame: (NBAGame) -> Void
    let openPlayer: (LabPlayerSelection) -> Void
    let navigate: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var side = LabLeaderSide.offense
    @State private var sort = ""
    @State private var ascending = false
    @ScaledMetric(relativeTo: .headline) private var resultHeight: CGFloat = 60
    private var palette: LabPadPalette { LabPadPalette() }
    private var finalGames: [NBAGame] { (session.schedule.value?.games ?? []).filter(\.isFinal).sorted { $0.date < $1.date } }
    private var upcoming: [NBAGame] { session.homeUpcomingGames }
    private var columns: [LabLeaderColumn] { session.sport.homeLeaderColumns(side) }
    private var sortKey: String {
        if !sort.isEmpty { return sort }
        if session.sport == .nhl { return side == .offense ? NHLPlayerStat.points.rawValue : NHLPlayerStat.wins.rawValue }
        if session.sport == .mlb { return side == .offense ? MLBPlayerStat.homeRuns.rawValue : MLBPlayerStat.pitchStrikeouts.rawValue }
        if session.sport == .nfl { return side == .offense ? NFLPlayerStat.passYards.leaderKey : NFLPlayerStat.tackles.leaderKey }
        return session.sport.leaderCategories[0].0
    }
    private var rows: [LabLeaderRow] { LabLeaderTable.homeRows(session.teamLeaders.value, sport: session.sport, sort: sortKey, ascending: ascending, side: side) }
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 16) {
                Image(session.team.logoAssetName).resizable().scaledToFit().frame(width: 60, height: 60).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    if let season = session.schedule.value?.season { Text(season).font(.caption.weight(.semibold)).foregroundStyle(palette.secondary) }
                    Text(session.team.fullName).font(.largeTitle.bold()).fixedSize(horizontal: false, vertical: true)
                    if let standing = session.standing {
                        Text("\(session.sport.record(standing)) · \(standing.conference) · #\(standing.rank)").font(.subheadline).foregroundStyle(palette.secondary)
                    }
                }
            }
            if !finalGames.isEmpty { recentResults }
            let layout = width >= 760 && !typeSize.usesExpandedReadingLayout
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
            layout {
                VStack(alignment: .leading, spacing: 24) {
                    if let next = upcoming.first {
                        LabPadGameCard(game: next, session: session, title: next.isLive ? "Live now" : "Up next", open: { openGame(next) })
                    }
                    LabPadSectionStatus(section: session.schedule)
                    if upcoming.count > 1 { upcomingList }
                    if upcoming.isEmpty, session.schedule.value != nil {
                        ContentUnavailableView("No upcoming games", systemImage: "calendar", description: Text("The next game will appear when the schedule is available."))
                    }
                }.frame(maxWidth: .infinity, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Text(session.team.conference).font(.headline)
                            Spacer()
                            Button("Full standings", systemImage: "arrow.right") { navigate("standings") }.font(.subheadline)
                        }
                        LabPadStandingTable(session: session, rows: homeStandings, compact: true)
                        LabPadSectionStatus(section: session.standings)
                        if let latest = finalGames.last {
                            Divider()
                            Button { openGame(latest) } label: {
                                ViewThatFits(in: .horizontal) {
                                    HStack { latestResult(latest); Spacer(); Text(score(latest)).font(.title.bold().monospacedDigit()) }
                                    VStack(alignment: .leading, spacing: 8) { latestResult(latest); Text(score(latest)).font(.title.bold().monospacedDigit()) }
                                }
                            }.buttonStyle(.plain).accessibilityIdentifier("lab.pad.latestGame")
                        }
                    }.labPadPanel()
                }.frame(maxWidth: .infinity, alignment: .topLeading)
            }
            leaders
        }.foregroundStyle(palette.ink).accessibilityElement(children: .contain).accessibilityIdentifier("lab.pad.home")
    }
    private var homeStandings: [NBAStanding] {
        let rows = (session.standings.value ?? []).filter { $0.conference == session.team.conference }.sorted { $0.rank < $1.rank }
        guard let selected = rows.first(where: { $0.id == session.team.id }), !rows.prefix(5).contains(where: { $0.id == selected.id }) else { return Array(rows.prefix(5)) }
        return Array(rows.prefix(4)) + [selected]
    }
    private var recentResults: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("LAST 10").font(.caption.weight(.semibold)).tracking(1.5).foregroundStyle(palette.secondary)
            HStack(spacing: width < 500 ? 4 : 8) {
                ForEach(Array(finalGames.suffix(10))) { game in
                    let won = game.won(session.team.id) == true
                    Button { openGame(game) } label: {
                        Text(session.sport.result(game, team: session.team.id)).font(.headline.bold())
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge).lineLimit(1)
                            .frame(maxWidth: .infinity, minHeight: max(48, resultHeight))
                            .foregroundStyle(won ? AppColor.night : AppColor.bone)
                            .background(won ? AppColor.amber : AppColor.nightCell, in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain)
                        .accessibilityLabel("\(session.sport.result(game, team: session.team.id)) against \(game.opponent(session.team.id).name), \(game.date.formatted(date: .abbreviated, time: .omitted))")
                        .accessibilityIdentifier("\(session.sport.key).pad.recentGame.\(game.id)")
                }
            }.accessibilityElement(children: .contain).accessibilityIdentifier("lab.pad.recentResults")
        }
    }
    private var upcomingList: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack { Text("On the schedule").font(.headline); Spacer(); Button("Calendar", systemImage: "arrow.right") { navigate("games") }.font(.subheadline) }
            VStack(spacing: 0) {
                ForEach(Array(upcoming.dropFirst())) { game in
                    LabPadGameRow(game: game, session: session, open: { openGame(game) })
                }
            }.labPadPanel(padding: 16)
        }
    }
    private var leaders: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Team leaders").font(.title2.bold())
                Spacer()
                Button("All players & stats", systemImage: "arrow.right") { navigate("stats") }.font(.subheadline)
            }
            if session.sport != .nba {
                Picker("Player group", selection: $side) {
                    ForEach(LabLeaderSide.allCases, id: \.self) {
                        Text(session.sport == .nhl ? ($0 == .offense ? "Skaters" : "Goalies") : session.sport == .mlb ? ($0 == .offense ? "Batting" : "Pitching") : $0.rawValue).tag($0)
                    }
                }.pickerStyle(.segmented).frame(maxWidth: 440)
            }
            LabPadSectionStatus(section: session.teamLeaders)
            if !rows.isEmpty {
                LabPadStatTable(rows: rows, columns: columns, width: width, sort: sortKey, ascending: ascending,
                                sport: session.sport, prefix: "homeLeaders", visibleRows: 5, onSort: { key in
                    if sortKey == key { ascending.toggle() } else { sort = key; ascending = key == "name" }
                }, openPlayer: openPlayer)
                Text("Tap a player for their profile · Scroll for more players and stats").font(.footnote).foregroundStyle(palette.secondary)
            } else if session.teamLeaders.value != nil { Text("No player statistics available.").foregroundStyle(palette.secondary) }
        }.onChange(of: side) { _, _ in sort = ""; ascending = false }
    }
    private func latestResult(_ game: NBAGame) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("LAST GAME · FINAL").font(.caption.weight(.semibold)).foregroundStyle(palette.secondary)
            Text("\(session.sport.result(game, team: session.team.id, abbreviated: false)) · \(game.opponent(session.team.id).name)").font(.subheadline)
        }
    }
    private func score(_ game: NBAGame) -> String { "\(game.side(session.team.id).score.map(String.init) ?? "—")–\(game.opponent(session.team.id).score.map(String.init) ?? "—")" }
}

struct LabPadGameCard: View {
    let game: NBAGame
    let session: NBASession
    let title: String
    let open: () -> Void
    var body: some View {
        let palette = LabPadPalette()
        VStack(spacing: 20) {
            HStack { Text(title).font(.headline); Spacer(); Text(game.date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day()).font(.subheadline).foregroundStyle(palette.secondary) }
            HStack(spacing: 12) {
                side(game.away)
                Text("at").font(.subheadline).foregroundStyle(palette.secondary)
                side(game.home)
            }
            if game.isLive || game.isFinal {
                Text("\(game.away.score.map(String.init) ?? "—")–\(game.home.score.map(String.init) ?? "—")").font(.largeTitle.bold().monospacedDigit())
                Text(game.status).font(.subheadline).foregroundStyle(palette.secondary)
            } else { Text(game.date, style: .time).font(.title.bold().monospacedDigit()) }
            if !game.venue.isEmpty { Text(game.venue).font(.subheadline).foregroundStyle(palette.secondary) }
            Button(action: open) { Label("Game details", systemImage: "arrow.right").frame(maxWidth: .infinity, minHeight: 44) }
                .buttonStyle(.bordered).accessibilityIdentifier("lab.pad.gameDetails")
        }.labPadPanel()
    }
    private func side(_ side: NBASide) -> some View {
        LabTeamLink(sport: session.sport, teamID: side.teamID) {
            VStack(spacing: 10) {
                if let team = session.sport.team(side.teamID) {
                    Image(team.logoAssetName).resizable().scaledToFit().frame(width: 60, height: 60).accessibilityHidden(true)
                }
                Text(session.sport.team(side.teamID)?.name ?? side.name).font(.headline).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity)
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
            }.padding(.vertical, 12).frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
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
        Text(matchup)
            .font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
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
