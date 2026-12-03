import SwiftUI

struct MLBBoxTable: View {
    let box: NBABoxScore
    let teamID: String
    let openPlayer: (NBAPlayerLine) -> Void
    @State private var pitching = false
    var body: some View {
        if let team = box.teams.first(where: { $0.id == teamID }) {
            Picker("Stat group", selection: $pitching) {
                Text("Batting").tag(false); Text("Pitching").tag(true)
            }.pickerStyle(.segmented).accessibilityIdentifier("mlb.box.group")
            let prefix = pitching ? "pitch-" : "bat-"
            let columns = pitching ? BDLMLBParse.pitchingBox : BDLMLBParse.battingBox
            let players = team.players.filter { $0.stats.keys.contains { $0.hasPrefix(prefix) } }.map { row in
                NBAPlayerLine(id: row.id, name: row.name, position: row.position, starter: false, didNotPlay: false,
                              stats: Dictionary(uniqueKeysWithValues: row.stats.filter { $0.key.hasPrefix(prefix) }.map { (String($0.key.dropFirst(prefix.count)), $0.value) }), participationKnown: false)
            }
            if players.isEmpty { Text("Player statistics have not been reported yet.").foregroundStyle(AppColor.boneDim) }
            else { LabBoxPlayerTable(players: players, columns: columns.map { ($0.0, $0.1) }, sport: "mlb", openPlayer: openPlayer).id(pitching) }
            HStack {
                ForEach(team.stats) { stat in
                    VStack { Text(stat.label).font(.caption); Text(stat.display).monospacedDigit() }.frame(maxWidth: .infinity)
                }
            }.nbaPanel()
        }
    }
}
