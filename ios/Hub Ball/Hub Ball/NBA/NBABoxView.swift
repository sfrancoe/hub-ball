import SwiftUI

struct NBABoxView: View {
    let session: NBASession
    let game: NBAGame
    @Environment(\.dismiss) private var dismiss
    @State private var selectedPlayer: LabPlayerSelection?
    @State private var teamID = ""
    private var store: NBASection<NBABoxScore> { session.box(game.id) }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    NBAScoreCard(game: store.value?.game ?? game, team: session.team, verifiedLive: store.isFresh)
                    if !game.completed && !game.isLive && store.value == nil {
                        VStack(alignment: .leading, spacing: 12) {
                            Label(game.date.formatted(date: .complete, time: .shortened), systemImage: "calendar")
                            if !game.venue.isEmpty { Label(game.venue, systemImage: "mappin.and.ellipse") }
                            Text(session.sport == .mlb ? "Player lines and inning scores will appear once the game begins." : "Player lines and period scores will appear once the game begins.").foregroundStyle(AppColor.boneDim)
                        }.nbaPanel()
                    } else {
                        NBASectionStatus(section: store)
                    }
                    if let box = store.value {
                        quarterTable(box.game)
                        Picker("Team box score", selection: $teamID) {
                            Text(box.game.away.abbreviation).tag(box.game.away.teamID)
                            Text(box.game.home.abbreviation).tag(box.game.home.teamID)
                        }.pickerStyle(.segmented)
                        if session.sport == .nhl { NHLBoxTable(box: box, teamID: teamID, openPlayer: openPlayer) }
                        if session.sport == .mlb { MLBBoxTable(box: box, teamID: teamID, openPlayer: openPlayer) }
                        if session.sport == .nfl { NFLBoxTable(box: box, teamID: teamID, openPlayer: openPlayer) }
                        if session.sport == .nba, let team = box.teams.first(where: { $0.id == teamID }) {
                            Text("Player box score").font(.title2.bold())
                            LabBoxPlayerTable(players: team.players, columns: [
                                ("PTS", "Points"), ("REB", "Rebounds"), ("AST", "Assists"),
                                ("STL", "Steals"), ("BLK", "Blocks"), ("MIN", "Minutes"),
                                ("FG", "Field goals made/attempted"), ("3PT", "Three-pointers made/attempted"),
                                ("FT", "Free throws made/attempted"), ("+/-", "Plus/minus")
                            ], sport: "nba", openPlayer: openPlayer)
                            if !team.stats.isEmpty {
                            Text("Team comparison").font(.title2.bold())
                            let other = box.teams.first { $0.id != team.id }
                            VStack(spacing: 14) {
                                HStack { Text(NBATeam.find(team.id)?.abbreviation ?? "Team"); Spacer(); Text(NBATeam.find(other?.id ?? "")?.abbreviation ?? "Opponent") }.font(.caption.bold()).foregroundStyle(AppColor.amber)
                                ForEach(team.stats.filter { ["fieldGoalPct", "threePointFieldGoalPct", "freeThrowPct", "totalRebounds", "assists", "totalTurnovers", "pointsInPaint", "fastBreakPoints"].contains($0.id) }) { stat in
                                    HStack {
                                        Text(stat.display).font(.headline.monospacedDigit()).frame(width: 45, alignment: .leading)
                                        Text(stat.label).font(.caption).foregroundStyle(AppColor.boneDim).frame(maxWidth: .infinity)
                                        Text(other?.stats.first { $0.id == stat.id }?.display ?? "—").font(.headline.monospacedDigit()).frame(width: 45, alignment: .trailing)
                                    }
                                }
                            }.nbaPanel()
                            }
                        }
                    }
                }.padding(16).frame(maxWidth: 900).frame(maxWidth: .infinity)
            }.background(AppColor.night).foregroundStyle(AppColor.bone)
                .navigationTitle("\(game.away.abbreviation) at \(game.home.abbreviation)").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { dismiss() }.tint(AppColor.amber) }
                .refreshable { await session.refreshBox(game.id) }
                .onAppear {
                    teamID = [game.home.teamID, game.away.teamID].contains(session.team.id) ? session.team.id : game.home.teamID
                    if game.isLive || game.completed { session.boxVisible(game.id, true) }
                }
                .onDisappear { session.boxVisible(game.id, false) }
        }.preferredColorScheme(.dark)
        .sheet(item: $selectedPlayer) { LabPlayerProfileView(selection: $0, session: session) }
    }
    private func openPlayer(_ player: NBAPlayerLine) {
        selectedPlayer = LabPlayerSelection(row: .init(athleteID: player.id, teamID: teamID, name: player.name, stats: [:]), sport: session.sport)
    }

    private func quarterTable(_ game: NBAGame) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(horizontalSpacing: 18, verticalSpacing: 12) {
                GridRow {
                    Text("TEAM")
                    ForEach(0..<max(game.home.quarters.count, game.away.quarters.count), id: \.self) { i in Text(session.sport.periodLabel(i, status: game.status)) }
                    Text("TOT")
                }.font(.caption.bold()).foregroundStyle(AppColor.boneDim)
                ForEach([game.away, game.home], id: \.teamID) { side in
                    GridRow {
                        Text(side.abbreviation).fontWeight(.bold)
                        ForEach(0..<max(game.home.quarters.count, game.away.quarters.count), id: \.self) { i in Text(i < side.quarters.count && side.quarters[i] >= 0 ? String(side.quarters[i]) : "—") }
                        Text(side.score.map(String.init) ?? "—").foregroundStyle(AppColor.amber)
                    }.font(.subheadline.monospacedDigit())
                }
            }
        }.nbaPanel()
    }
}
