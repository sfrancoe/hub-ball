import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Deep-link parser shared by Home Screen Widgets & Live Activities (`hubball://team/<sport>/<id>` or `hubball://my-teams`).
nonisolated enum HubBallDeepLink: Equatable, Sendable {
    case myTeams
    case team(sport: LabSport, teamID: String)

    static func parse(_ url: URL) -> HubBallDeepLink? {
        guard url.scheme?.lowercased() == "hubball" else { return nil }
        let host = (url.host ?? "").lowercased()
        if host == "my-teams" { return .myTeams }
        if host == "team" {
            let parts = url.pathComponents.filter { $0 != "/" }
            guard parts.count >= 2,
                  let sport = LabSport(rawValue: parts[0].uppercased()),
                  sport.team(parts[1]) != nil else { return nil }
            return .team(sport: sport, teamID: parts[1])
        }
        return nil
    }

    static func teamURL(sport: LabSport, teamID: String) -> URL {
        URL(string: "hubball://team/\(sport.key)/\(teamID)")!
    }

    static var myTeamsURL: URL {
        URL(string: "hubball://my-teams")!
    }
}

nonisolated final class HubBallLiveActivityManager: Sendable {
    static let shared = HubBallLiveActivityManager()

    func reloadWidgets() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    #if canImport(ActivityKit)
    var canStartLiveActivities: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    func hasActiveActivity(for gameID: String) -> Bool {
        Activity<HubBallGameAttributes>.activities.contains { $0.attributes.gameID == gameID }
    }

    @discardableResult
    func startOrUpdate(game: NBAGame, sport: LabSport) async -> Bool {
        guard canStartLiveActivities else { return false }
        let awayTeam = sport.team(game.away.teamID)
        let homeTeam = sport.team(game.home.teamID)
        let state = HubBallGameAttributes.ContentState(
            awayScore: game.away.score ?? 0,
            homeScore: game.home.score ?? 0,
            statusText: game.status.isEmpty ? (game.isFinal ? "Final" : "Live") : game.status,
            isFinal: game.isFinal,
            updatedAt: Date()
        )
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(300))

        if let existing = Activity<HubBallGameAttributes>.activities.first(where: { $0.attributes.gameID == game.id }) {
            await existing.update(content)
            return true
        }

        let attributes = HubBallGameAttributes(
            gameID: game.id,
            sport: sport.rawValue,
            awayAbbr: game.away.abbreviation,
            homeAbbr: game.home.abbreviation,
            awayColorHex: awayTeam?.color ?? "#3B9EFF",
            homeColorHex: homeTeam?.color ?? "#30D158",
            broadcast: game.broadcast
        )
        do {
            _ = try Activity<HubBallGameAttributes>.request(attributes: attributes, content: content, pushType: nil)
            return true
        } catch {
            return false
        }
    }

    func end(gameID: String) async {
        guard let existing = Activity<HubBallGameAttributes>.activities.first(where: { $0.attributes.gameID == gameID }) else { return }
        let finalState = HubBallGameAttributes.ContentState(
            awayScore: existing.content.state.awayScore,
            homeScore: existing.content.state.homeScore,
            statusText: "Final",
            isFinal: true,
            updatedAt: Date()
        )
        await existing.end(ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: .default)
    }
    #endif
}
