import Foundation
import Testing
@testable import Hub_Ball

@Suite("Original-app four-sport upgrade preferences")
@MainActor
struct FourSportUpgradeTests {
    private func withDefaults(_ body: (UserDefaults) throws -> Void) rethrows {
        let suite = "HubBallFourSportUpgrade-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(defaults)
    }

    @Test func preservesEveryOriginalMLBSelectionAndExistingPreferences() throws {
        #expect(LabSport.mlb.teams.count == 30)
        for original in HubTeam.allCases {
            try withDefaults { defaults in
                defaults.set(original.id, forKey: HubPreferences.selectedTeamKey)
                defaults.set("home,stories,standings,schedule", forKey: HubPreferences.pageOrderKey)
                defaults.set(true, forKey: HubPreferences.completedTeamOnboardingKey)
                FourSportPreferences.migrate(defaults)
                let selected = try #require(LabSport.mlb.teams.first { $0.hubTeamID == original.id })
                #expect(defaults.string(forKey: "lab.mlb.team") == selected.id)
                #expect(defaults.string(forKey: "lab.sport") == "MLB")
                #expect(LabFavorites.contains(selected, stored: defaults.string(forKey: "lab.favoriteTeams") ?? ""))
                #expect(defaults.bool(forKey: FourSportPreferences.onboardingKey))
                #expect(defaults.string(forKey: HubPreferences.selectedTeamKey) == original.id)
                #expect(defaults.string(forKey: HubPreferences.pageOrderKey) == "home,stories,standings,schedule")
                #expect(defaults.bool(forKey: HubPreferences.completedTeamOnboardingKey))
            }
        }
    }

    @Test func migrationIsIdempotentAndRetainsLaterSportAndTeamChoices() {
        withDefaults { defaults in
            defaults.set("philadelphia", forKey: HubPreferences.selectedTeamKey)
            FourSportPreferences.migrate(defaults)
            let basketball = LabSport.nba.defaultTeam
            FourSportPreferences.choose(basketball, defaults: defaults)
            FourSportPreferences.migrate(defaults)
            #expect(defaults.string(forKey: "lab.sport") == "NBA")
            #expect(defaults.string(forKey: "lab.nba.team") == basketball.id)
            #expect(defaults.string(forKey: HubPreferences.selectedTeamKey) == "philadelphia")
        }
    }

    @Test func aFreshInstallOrUnknownOldTeamNeedsOnboarding() {
        for old in [nil, "unknown-team"] as [String?] {
            withDefaults { defaults in
                if let old { defaults.set(old, forKey: HubPreferences.selectedTeamKey) }
                FourSportPreferences.migrate(defaults)
                #expect(!defaults.bool(forKey: FourSportPreferences.onboardingKey))
                #expect(defaults.string(forKey: "lab.sport") == nil)
            }
        }
    }

    @Test func existingFourSportChoicesAndFavoritesSurviveTheBridge() {
        withDefaults { defaults in
            let hockey = LabSport.nhl.defaultTeam
            defaults.set("boston", forKey: HubPreferences.selectedTeamKey)
            defaults.set(hockey.sport.rawValue, forKey: "lab.sport")
            defaults.set(hockey.id, forKey: "lab.nhl.team")
            defaults.set(LabFavorites.key(hockey), forKey: "lab.favoriteTeams")
            FourSportPreferences.migrate(defaults)
            #expect(defaults.string(forKey: "lab.sport") == "NHL")
            #expect(LabFavorites.contains(hockey, stored: defaults.string(forKey: "lab.favoriteTeams") ?? ""))
        }
    }

    @Test func importsAdditionalMLBFavoritesOnceAndKeepsOtherSports() throws {
        try withDefaults { defaults in
            let selected = try #require(LabSport.mlb.teams.first { $0.hubTeamID == "new-york" })
            let second = try #require(LabSport.mlb.teams.first { $0.hubTeamID == "boston" })
            let third = try #require(LabSport.mlb.teams.first { $0.hubTeamID == "philadelphia" })
            let hockey = LabSport.nhl.defaultTeam
            let legacy = "philadelphia,unknown-team,boston,philadelphia"
            defaults.set(legacy, forKey: "hubFavoriteTeamIDs")
            defaults.set("new-york", forKey: HubPreferences.selectedTeamKey)
            defaults.set(LabFavorites.key(hockey), forKey: "lab.favoriteTeams")

            FourSportPreferences.migrate(defaults)
            let stored = try #require(defaults.string(forKey: "lab.favoriteTeams"))
            let actual = stored.split(separator: ",").map(String.init).sorted()
            #expect(actual == [selected, second, third, hockey].map(LabFavorites.key).sorted())
            #expect(defaults.string(forKey: "hubFavoriteTeamIDs") == legacy)
            #expect(defaults.string(forKey: "lab.mlb.team") == selected.id)

            let edited = LabFavorites.toggled(second, stored: stored)
            defaults.set(edited, forKey: "lab.favoriteTeams")
            FourSportPreferences.migrate(defaults)
            #expect(defaults.string(forKey: "lab.favoriteTeams") == edited)
        }
    }

    @Test func completingAnMLBChoiceKeepsTheLegacyTeamBridgeInSync() {
        withDefaults { defaults in
            let team = LabSport.mlb.teams.first { $0.hubTeamID == "new-york" }!
            FourSportPreferences.choose(team, defaults: defaults)
            #expect(defaults.string(forKey: HubPreferences.selectedTeamKey) == "new-york")
            #expect(defaults.string(forKey: "lab.mlb.team") == team.id)
            #expect(defaults.bool(forKey: FourSportPreferences.onboardingKey))
        }
    }

    @Test func multiTeamOnboardingSavesAllFavoritesAndActivatesFirstPick() throws {
        try withDefaults { defaults in
            let celtics = try #require(LabSport.nba.team("2"))
            let patriots = try #require(LabSport.nfl.team("17"))
            let bruins = try #require(LabSport.nhl.team("1"))
            FourSportPreferences.chooseMany([celtics, patriots, bruins], defaults: defaults)
            #expect(defaults.string(forKey: "lab.sport") == "NBA")
            #expect(defaults.string(forKey: "lab.nba.team") == "2")
            #expect(defaults.string(forKey: "lab.nfl.team") == "17")
            #expect(defaults.string(forKey: "lab.nhl.team") == "1")
            let stored = try #require(defaults.string(forKey: "lab.favoriteTeams"))
            #expect(LabFavorites.contains(celtics, stored: stored))
            #expect(LabFavorites.contains(patriots, stored: stored))
            #expect(LabFavorites.contains(bruins, stored: stored))
            #expect(defaults.bool(forKey: FourSportPreferences.onboardingKey))
        }
    }
}
