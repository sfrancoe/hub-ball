import SwiftUI

nonisolated struct LabRosterEntry: Identifiable, Sendable {
    let providerID: Int
    let name: String
    let position: String
    let jersey: String
    let teamID: String
    let sport: LabSport
    var id: String { selection.id }
    var detail: String { [position, jersey.isEmpty ? "" : "#" + jersey].filter { !$0.isEmpty }.joined(separator: " · ") }
    var selection: LabPlayerSelection {
        let prefix = sport == .nba ? "bdl-" : "bdl-\(sport.key)-"
        return LabPlayerSelection(row: LabLeaderRow(athleteID: prefix + String(providerID), teamID: teamID, name: name, stats: [:]), sport: sport)
    }
}

extension NBASession {
    var rosterEntries: [LabRosterEntry] {
        switch sport {
        case .nba: (roster.value ?? []).map { entry($0.id, name: $0.name, position: $0.position, jersey: $0.jersey ?? "") }
        case .nfl: (nflRoster.value ?? []).map { entry($0.id, name: $0.name, position: $0.position, jersey: $0.jersey) }
        case .mlb: (mlbRoster.value ?? []).map { entry($0.id, name: $0.name, position: $0.position, jersey: $0.jersey) }
        case .nhl: (nhlRoster.value ?? []).map { entry($0.id, name: $0.name, position: $0.position, jersey: $0.jersey) }
        }
    }
    var rosterAvailable: Bool {
        switch sport {
        case .nba: roster.value != nil
        case .nfl: nflRoster.value != nil
        case .mlb: mlbRoster.value != nil
        case .nhl: nhlRoster.value != nil
        }
    }
    private func entry(_ id: Int, name: String, position: String, jersey: String) -> LabRosterEntry {
        .init(providerID: id, name: name, position: position, jersey: jersey, teamID: team.id, sport: sport)
    }
}

/// A roster failure must remain visible while independently loaded stats stay usable.
struct LabRosterStatus: View {
    let session: NBASession
    var body: some View {
        switch session.sport {
        case .nba: status(session.roster)
        case .nfl: status(session.nflRoster)
        case .mlb: status(session.mlbRoster)
        case .nhl: status(session.nhlRoster)
        }
    }
    @ViewBuilder private func status<T: Codable & Sendable>(_ section: NBASection<T>) -> some View {
        NBASectionStatus(section: section)
        if section.error != nil {
            Button("Retry roster") { Task { _ = await session.load("players", force: true) } }
                .font(.caption).disabled(section.loading)
        }
    }
}
