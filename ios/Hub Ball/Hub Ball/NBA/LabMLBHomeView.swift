import SwiftUI

/// The Lab's baseball Home shares the four-sport layout. The shipping MLB Home
/// and every existing MLB destination remain on their original code path.
struct LabMLBHomeView: View {
    @Environment(NBASession.self) private var session
    @AppStorage(HubPreferences.selectedTeamKey) private var selectedTeam = HubTeam.boston.id
    @State private var selectedGame: NBAGame?
    let navigate: (String) -> Void
    private var teamID: Binding<String> {
        Binding(get: { session.team.id }, set: { id in
            if let hubID = LabSport.mlb.team(id)?.hubTeamID { selectedTeam = hubID }
        })
    }
    var body: some View {
        GeometryReader { geometry in
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                NBATodayView(session: session, teamID: teamID, availableHeight: max(0, geometry.size.height - 28), open: { selectedGame = $0 }, navigate: navigate)
            }
            .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 16)
            .frame(maxWidth: 900).frame(maxWidth: .infinity)
            .frame(minHeight: geometry.size.height, alignment: .top)
        }
        .refreshable { await session.refresh("today") }
        .onAppear { session.visible("today", true) }
        .onDisappear { session.visible("today", false) }
        .sheet(item: $selectedGame) { game in NBABoxView(session: session, game: game) }
        }
    }
}
