import SwiftUI

struct NHLBoxTable: View {
    let box: NBABoxScore
    let teamID: String
    let openPlayer: (NBAPlayerLine) -> Void
    @State private var group = NHLPlayerGroup.skaters
    var body: some View {
        if let team = box.teams.first(where: { $0.id == teamID }) {
            Picker("Player group", selection: $group) {
                ForEach(NHLPlayerGroup.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).accessibilityIdentifier("nhl.box.group")
            let players = team.players.filter { ($0.position == "G") == (group == .goalies) }
            if players.isEmpty {
                Text("No \(group.rawValue.lowercased()) reported.").font(.subheadline).foregroundStyle(AppColor.boneDim)
            } else {
                LabBoxPlayerTable(players: players, columns: (group == .skaters ? BDLNHLParse.skaterBox : BDLNHLParse.goalieBox).map { ($0.0, $0.1) }, sport: "nhl", openPlayer: openPlayer).id(group)
            }
            ForEach(team.stats) { stat in
                HStack { Text(stat.label); Spacer(); Text(stat.display).monospacedDigit() }.font(.subheadline)
            }
        }
    }
}
