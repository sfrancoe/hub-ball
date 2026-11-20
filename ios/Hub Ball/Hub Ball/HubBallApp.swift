//
//  HubBallApp.swift
//  Hub Ball
//
//  Created by Scott Francoeur on 8/31/26.
//

import SwiftUI

@main
struct HubBallApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: AppModel?
    init() {
        #if HUB_FOUR_SPORTS
        HubScreenFiles.registerBackgroundRefresh()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-reset-four-sport-onboarding"),
           ProcessInfo.processInfo.environment["HUB_FOUR_SPORT_UI_TESTS"] == "1",
           Bundle.main.bundleIdentifier == "com.sfrancoe.HubBall" {
            let keys = [FourSportPreferences.migrationKey, FourSportPreferences.onboardingKey,
                HubPreferences.selectedTeamKey, HubPreferences.completedTeamOnboardingKey,
                "lab.sport", "lab.favoriteTeams"] + LabSport.allCases.map { "lab.\($0.key).team" }
            for key in keys { UserDefaults.standard.removeObject(forKey: key) }
        }
        #endif
        if Bundle.main.bundleIdentifier == "com.sfrancoe.HubBall",
           ProcessInfo.processInfo.environment["HUB_UNIT_TESTS"] != "1" {
            FourSportPreferences.migrate(.standard)
        }
        #endif
        #if HUB_NBA_PROTOTYPE
        BDLCredential.bootstrap()
        #endif
        #if HUB_NBA_PROTOTYPE && DEBUG
        if ProcessInfo.processInfo.environment["NBA_RESET_PREFERENCES"] == "1" {
            for sport in ["mlb", "nba", "nfl", "nhl"] {
                UserDefaults.standard.removeObject(forKey: "lab.stats.group." + sport)
            }
            UserDefaults.standard.set("NBA", forKey: "lab.sport")
            UserDefaults.standard.set("2", forKey: "lab.nba.team")
            UserDefaults.standard.set("17", forKey: "lab.nfl.team")
            UserDefaults.standard.set("1", forKey: "lab.nhl.team")
            UserDefaults.standard.set("2", forKey: "lab.mlb.team")
            UserDefaults.standard.set("ppr", forKey: "lab.nfl.fantasy.scoring")
        }
        #endif
        #if DEBUG
        // Reset once, rather than pinning the preference through a launch-argument
        // override, so UI tests can exercise the real completion write.
        if ProcessInfo.processInfo.arguments.contains("-reset-team-onboarding") {
            UserDefaults.standard.set(false, forKey: HubPreferences.completedTeamOnboardingKey)
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if ProcessInfo.processInfo.environment["HUB_UNIT_TESTS"] == "1" { Color.clear }
                else if let model {
                    #if HUB_FOUR_SPORTS
                    FourSportRoot().environment(model)
                    #elseif HUB_NBA_PROTOTYPE
                    NBALabRoot().environment(model)
                    #else
                    ContentView().environment(model)
                    #endif
                }
                else { ProgressView().task { model = AppModel() } }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background {
                    model?.scheduler.setBackground(true)
                    #if HUB_FOUR_SPORTS
                    HubScreenFiles.scheduleRefresh()
                    #endif
                }
                if phase == .active { model?.scheduler.setBackground(false) }
            }
        }
    }
}
