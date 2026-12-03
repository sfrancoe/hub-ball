import SwiftUI

struct NFLBoxTable: View {
    let box: NBABoxScore
    let teamID: String
    let openPlayer: (NBAPlayerLine) -> Void
    var body: some View {
        if let team = box.teams.first(where: { $0.id == teamID }) {
            Text("Player box score").font(.title2.bold())
            if team.players.isEmpty {
                Text("Player statistics have not been reported yet.").foregroundStyle(AppColor.boneDim)
            } else {
                LabBoxPlayerTable(players: team.players,
                                  columns: BDLNFLParse.boxColumns.map { ($0.0, $0.1) }, sport: "nfl", openPlayer: openPlayer)
            }
            if !team.stats.isEmpty {
                Text("Team comparison").font(.title2.bold())
                let other = box.teams.first { $0.id != teamID }
                VStack(spacing: 14) {
                    HStack {
                        Text(LabSport.nfl.team(teamID)?.abbreviation ?? "Team"); Spacer()
                        Text(LabSport.nfl.team(other?.id ?? "")?.abbreviation ?? "Opponent")
                    }.font(.caption.bold()).foregroundStyle(AppColor.amber)
                    ForEach(team.stats) { stat in
                        HStack {
                            Text(stat.display).monospacedDigit()
                            Text(stat.label).font(.caption).frame(maxWidth: .infinity)
                            Text(other?.stats.first { $0.id == stat.id }?.display ?? "—").monospacedDigit()
                        }
                    }
                }.nbaPanel().accessibilityIdentifier("nfl.box.teamComparison")
            }
        }
    }
}
