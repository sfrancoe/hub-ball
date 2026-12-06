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
            HubBallSubscriptionStore.shared.start()
        }
        #endif
        #if HUB_NBA_PROTOTYPE
        BDLCredential.bootstrap()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if ProcessInfo.processInfo.environment["HUB_UNIT_TESTS"] == "1" { Color.clear }
                else {
                    #if HUB_NBA_PROTOTYPE
                    NBALabRoot()
                    #else
                    FourSportRoot()
                    #endif
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background {
                    #if HUB_FOUR_SPORTS
                    HubScreenFiles.scheduleRefresh()
                    #endif
                }
            }
        }
    }
}
