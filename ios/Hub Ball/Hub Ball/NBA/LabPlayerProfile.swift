import SwiftUI

/// Keep league identity alongside the provider ID: numeric IDs overlap across sports.
nonisolated struct LabPlayerSelection: Identifiable, Sendable {
    let athleteID: String
    let name: String
    let teamID: String
    let sport: LabSport
    var id: String { "\(sport.key):\(athleteID)" }
    init(row: LabLeaderRow, sport: LabSport) {
        athleteID = row.athleteID; name = row.name; teamID = row.teamID; self.sport = sport
    }
    func providerID() throws -> Int {
        let prefix = sport == .nba ? "bdl-" : "bdl-\(sport.key)-"
        guard athleteID.hasPrefix(prefix), let id = Int(athleteID.dropFirst(prefix.count)), id > 0 else {
            throw BDLError.invalidResponse
        }
        return id
    }
}

struct LabPlayerProfileView: View {
    let selection: LabPlayerSelection
    let session: NBASession
    @Environment(\.dismiss) private var dismiss
    @State private var player: Player?
    @State private var error: String?
    @State private var attempt = 0
    private enum Player {
        case nba(BDLPlayer), nfl(NFLPlayer), mlb(MLBPlayer), nhl(NHLPlayer)
    }
    var body: some View {
        Group {
            switch player {
            case .nba(let value): NBACareerView(player: value, provider: session.playerProvider)
                    .onAppear { LabPilotMeasurements.mark("profile.firstContentObserved", scope: "profile", key: "bdl-\(value.id)") }
            case .nfl(let value): NFLPlayerProfile(player: value, team: selection.sport.team(selection.teamID), provider: session.nflPlayerProvider)
            case .mlb(let value): MLBPlayerProfile(player: value, team: selection.sport.team(selection.teamID), provider: session.mlbPlayerProvider)
            case .nhl(let value): NHLPlayerProfile(player: value, team: selection.sport.team(selection.teamID), provider: session.nhlPlayerProvider)
            case nil:
                NavigationStack {
                    VStack(spacing: 16) {
                        Text(selection.name).font(AppFont.displayMedium)
                        if let error {
                            Text(error).font(.subheadline).multilineTextAlignment(.center)
                            Button("Retry") { attempt += 1 }
                        } else {
                            ProgressView("Loading player profile…")
                        }
                    }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(AppColor.night).foregroundStyle(AppColor.bone)
                        .navigationTitle("Player profile").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                }
            }
        }
        .tint(AppColor.amber).preferredColorScheme(.dark)
        .task(id: attempt) { await load() }
    }
    private func load() async {
        error = nil
        do {
            let id = try selection.providerID()
            let result: Player
            switch selection.sport {
            case .nba: result = .nba(try await session.playerProvider.player(id, force: attempt > 0))
            case .nfl: result = .nfl(try await session.nflPlayerProvider.player(id, force: attempt > 0))
            case .mlb: result = .mlb(try await session.mlbPlayerProvider.player(id, force: attempt > 0))
            case .nhl: result = .nhl(try await session.nhlPlayerProvider.player(id, force: attempt > 0))
            }
            try Task.checkCancellation()
            player = result
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }
}
