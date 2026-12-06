import Foundation

/// Legacy 1.x favorites storage key, kept solely for one-time migration into four-sport favorites.
enum TeamFavoritesStorage {
    static let key = "hubFavoriteTeamIDs"
}

/// A one-time bridge for the original Hub Ball identity. Lab keeps its own
/// defaults container and does not invoke this migration.
@MainActor enum FourSportPreferences {
    static let migrationKey = "hubFourSportMigrationVersion"
    static let onboardingKey = "hubFourSportCompletedOnboarding"

    static func migrate(_ defaults: UserDefaults) {
        guard defaults.integer(forKey: migrationKey) < 1 else { return }
        let legacyFavorites = defaults.string(forKey: TeamFavoritesStorage.key) ?? ""
        let favoriteIDs = Set(legacyFavorites.split(separator: ",").map(String.init))
        for team in LabSport.mlb.teams {
            if let id = team.hubTeamID, favoriteIDs.contains(id) {
                addFavorite(team, defaults: defaults)
            }
        }
        let previousID = defaults.string(forKey: HubPreferences.selectedTeamKey)
        if let previousID, let previous = LabSport.mlb.teams.first(where: { $0.hubTeamID == previousID }) {
            if !validSelection(.mlb, defaults: defaults) {
                defaults.set(previous.id, forKey: "lab.mlb.team")
            }
            if !validCurrentSelection(defaults) { defaults.set(LabSport.mlb.rawValue, forKey: "lab.sport") }
            addFavorite(previous, defaults: defaults)
            defaults.set(true, forKey: onboardingKey)
        } else if validCurrentSelection(defaults) {
            defaults.set(true, forKey: onboardingKey)
        } else {
            defaults.set(false, forKey: onboardingKey)
        }
        // Preserve hubSelectedTeam, hubPageOrder and the original onboarding
        // flag for existing MLB destinations and a compatible reinstall.
        defaults.set(1, forKey: migrationKey)
    }

    static func choose(_ team: NBATeam, defaults: UserDefaults) {
        chooseMany([team], defaults: defaults)
    }

    static func chooseMany(_ teams: [NBATeam], defaults: UserDefaults) {
        let valid = teams.filter { team in team.sport.teams.contains(where: { $0.id == team.id }) }
        guard let primary = valid.first else { return }
        for team in valid.reversed() {
            defaults.set(team.id, forKey: "lab.\(team.sport.key).team")
            if let hubID = team.hubTeamID { defaults.set(hubID, forKey: HubPreferences.selectedTeamKey) }
        }
        for team in valid { addFavorite(team, defaults: defaults) }
        defaults.set(primary.id, forKey: "lab.\(primary.sport.key).team")
        defaults.set(primary.sport.rawValue, forKey: "lab.sport")
        if let hubID = primary.hubTeamID { defaults.set(hubID, forKey: HubPreferences.selectedTeamKey) }
        defaults.set(true, forKey: onboardingKey)
        defaults.set(1, forKey: migrationKey)
    }

    private static func validSelection(_ sport: LabSport, defaults: UserDefaults) -> Bool {
        guard let id = defaults.string(forKey: "lab.\(sport.key).team") else { return false }
        return sport.team(id) != nil
    }
    private static func validCurrentSelection(_ defaults: UserDefaults) -> Bool {
        guard let raw = defaults.string(forKey: "lab.sport"), let sport = LabSport(rawValue: raw) else { return false }
        return validSelection(sport, defaults: defaults)
    }
    private static func addFavorite(_ team: NBATeam, defaults: UserDefaults) {
        let existing = defaults.string(forKey: "lab.favoriteTeams") ?? ""
        if !LabFavorites.contains(team, stored: existing) {
            defaults.set(LabFavorites.toggled(team, stored: existing), forKey: "lab.favoriteTeams")
        }
    }
}
