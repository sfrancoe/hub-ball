import Foundation
import BackgroundTasks

enum HubScreenFiles {
    private static let taskID = "com.sfrancoe.HubBall.refresh-screens"

    static func providerID(_ team: NBATeam) -> Int? {
        team.bdlID ?? (team.sport == .nba ? BDLParse.teamIDs.first(where: { $0.value == team.id })?.key : nil)
    }

    static func path(sport: LabSport, screen: String) -> String {
        let year = switch sport {
        case .nba: BDLParse.season()
        case .mlb: BDLMLBParse.season()
        case .nfl: BDLNFLParse.season()
        case .nhl: BDLNHLParse.season()
        }
        return "v1/\(sport.key)/seasons/\(year)/\(screen).json"
    }

    @discardableResult static func prefetchFavorites() async -> Bool {
        guard HubStatsConfiguration.enabled else { return false }
        let stored = UserDefaults.standard.string(forKey: "lab.favoriteTeams") ?? ""
        var success = true
        for sport in LabSport.allCases {
            for team in sport.teams where LabFavorites.contains(team, stored: stored) {
                guard let id = providerID(team) else { continue }
                for screen in ["home", "players"] {
                    if Task.isCancelled { return false }
                    do { _ = try await HubStatsTransport.shared.refreshScreen(path(sport: sport, screen: "teams/\(id)/\(screen)")) }
                    catch { success = false }
                }
            }
        }
        return success
    }

    static func registerBackgroundRefresh() {
        guard HubStatsConfiguration.enabled, ProcessInfo.processInfo.environment["HUB_UNIT_TESTS"] != "1" else { return }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: .main) { task in
            let work = Task { @MainActor in
                scheduleRefresh()
                let success = await prefetchFavorites()
                task.setTaskCompleted(success: success && !Task.isCancelled)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    static func scheduleRefresh() {
        guard HubStatsConfiguration.enabled else { return }
        let request = BGAppRefreshTaskRequest(identifier: taskID)
        request.earliestBeginDate = Date().addingTimeInterval(15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
