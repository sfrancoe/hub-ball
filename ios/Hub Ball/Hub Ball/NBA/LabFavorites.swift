import SwiftUI

nonisolated enum LabFavorites {
    static func key(_ team: NBATeam) -> String { "\(team.sport.key):\(team.id)" }
    static func contains(_ team: NBATeam, stored: String) -> Bool {
        stored.split(separator: ",").contains(Substring(key(team)))
    }
    static func toggled(_ team: NBATeam, stored: String) -> String {
        var keys = Set(stored.split(separator: ",").map(String.init))
        if !keys.insert(key(team)).inserted { keys.remove(key(team)) }
        return keys.sorted().joined(separator: ",")
    }
    static func sorted(_ teams: [NBATeam], stored: String) -> [NBATeam] {
        teams.sorted {
            let a = contains($0, stored: stored), b = contains($1, stored: stored)
            return a != b ? a : $0.fullName < $1.fullName
        }
    }
}

struct LabFavoriteButton: View {
    let team: NBATeam
    @AppStorage("lab.favoriteTeams") private var favorites = ""
    var body: some View {
        let saved = LabFavorites.contains(team, stored: favorites)
        Button { favorites = LabFavorites.toggled(team, stored: favorites) } label: {
            Image(systemName: saved ? "star.fill" : "star")
                .foregroundStyle(.white).frame(width: 44, height: 44)
        }.buttonStyle(.plain)
            .accessibilityLabel("\(saved ? "Unfavorite" : "Favorite") \(team.fullName)")
            .accessibilityValue(saved ? "Favorite" : "Not favorite")
            .accessibilityIdentifier("\(team.sport.key).favorite.\(team.id)")
    }
}
