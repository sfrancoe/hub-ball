import Foundation
import Observation

/// Lightweight Codable summary written to shared storage so Home Screen Widgets & Live Activities
/// can display up-to-the-minute scores for all favorite teams without duplicating API logic.
nonisolated struct MyTeamWidgetItem: Codable, Identifiable, Sendable, Equatable {
    let key: String
    let sport: String
    let teamID: String
    let teamName: String
    let abbreviation: String
    let primaryHex: String
    let alternateHex: String?
    let record: String?
    let rankLabel: String?
    let isLive: Bool
    let statusLabel: String?
    let opponentAbbr: String?
    let opponentName: String?
    let isHome: Bool
    let teamScore: Int?
    let opponentScore: Int?
    let gameDate: Date?
    let broadcast: String?
    let lastResultLabel: String?
    let lastResultWon: Bool?
    let updatedAt: Date

    var id: String { key }
}

nonisolated struct MyTeamsWidgetSnapshot: Codable, Sendable {
    let generatedAt: Date
    let teams: [MyTeamWidgetItem]
}

nonisolated enum MyTeamsSnapshotBridge {
    static let appGroupID = "group.com.sfrancoe.HubBall"
    static let fileName = "my-teams-widget-snapshot.json"

    static var storageURL: URL? {
        if let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return groupURL.appendingPathComponent(fileName)
        }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent(fileName)
    }

    static func save(_ snapshot: MyTeamsWidgetSnapshot) {
        guard let url = storageURL else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func load() -> MyTeamsWidgetSnapshot? {
        guard let url = storageURL, let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(MyTeamsWidgetSnapshot.self, from: data)
    }
}

nonisolated enum MyTeamsSorting {
    /// Priority: Live games first -> Games today (soonest first) -> Next upcoming (soonest first) -> League order -> Team name.
    static func rank(
        team: NBATeam,
        featuredGame: NBAGame?,
        isLive: Bool,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> (bucket: Int, time: TimeInterval, leagueIndex: Int, name: String) {
        let leagueIndex = LabSport.leagueBarOrder.firstIndex(of: team.sport) ?? 99
        if isLive, let game = featuredGame {
            return (0, game.date.timeIntervalSince1970, leagueIndex, team.fullName)
        }
        if let game = featuredGame, !game.completed {
            if calendar.isDate(game.date, inSameDayAs: now) {
                return (1, game.date.timeIntervalSince1970, leagueIndex, team.fullName)
            }
            return (2, game.date.timeIntervalSince1970, leagueIndex, team.fullName)
        }
        return (3, Date.distantFuture.timeIntervalSince1970, leagueIndex, team.fullName)
    }

    static func resolveTeams(favoritesRaw: String, defaults: UserDefaults = .standard) -> [NBATeam] {
        let starred: [NBATeam] = LabSport.leagueBarOrder.flatMap { sport in
            sport.teams
                .filter { LabFavorites.contains($0, stored: favoritesRaw) }
                .sorted { $0.fullName < $1.fullName }
        }
        if !starred.isEmpty { return starred }
        // Fallback so My Teams is never empty: show the user's current team in each of the 4 leagues.
        return LabSport.leagueBarOrder.map { sport in
            let savedID = defaults.string(forKey: "lab.\(sport.key).team") ?? ""
            return sport.team(savedID) ?? sport.defaultTeam
        }
    }
}

@MainActor @Observable final class MyTeamsStore {
    private(set) var sessions: [String: NBASession] = [:]
    private(set) var orderedTeams: [NBATeam] = []
    private(set) var isRefreshing = false
    private(set) var lastUpdated: Date?

    /// Always reflects the latest live/today/upcoming priority as sessions refresh or stream live updates.
    var displayedTeams: [NBATeam] { sortedTeams(orderedTeams) }

    func sync(
        favoritesRaw: String,
        activeSport: LabSport? = nil,
        activeTeamID: String? = nil,
        isPro: Bool = HubBallSubscriptionStore.shared.isPro,
        defaults: UserDefaults = .standard
    ) {
        let allResolved = MyTeamsSorting.resolveTeams(favoritesRaw: favoritesRaw, defaults: defaults)
        let sport = activeSport ?? LabSport(rawValue: defaults.string(forKey: "lab.sport") ?? "") ?? .nba
        let teamID = activeTeamID ?? defaults.string(forKey: "lab.\(sport.key).team") ?? sport.defaultTeamID
        let resolved = HubBallSubscriptionPolicy.allowedMyTeams(
            from: allResolved,
            activeSport: sport,
            activeTeamID: teamID,
            isPro: isPro
        )
        let keys = Set(resolved.map(LabFavorites.key))

        // Stop & prune removed teams
        for (key, session) in sessions where !keys.contains(key) {
            session.scheduler.stop()
            sessions.removeValue(forKey: key)
        }
        for team in resolved {
            let key = LabFavorites.key(team)
            if sessions[key] == nil {
                sessions[key] = NBASession(team: team)
            }
        }
        orderedTeams = sortedTeams(resolved)
    }

    func session(for team: NBATeam) -> NBASession? {
        sessions[LabFavorites.key(team)]
    }

    func refreshAll(force: Bool = false) async {
        guard !orderedTeams.isEmpty else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let keys = orderedTeams.map(LabFavorites.key)
        await withTaskGroup(of: Void.self) { group in
            for key in keys {
                group.addTask {
                    await self.refreshSession(key: key, force: force)
                }
            }
        }

        orderedTeams = sortedTeams(orderedTeams)
        lastUpdated = Date()
        persistWidgetSnapshot()
    }

    private func refreshSession(key: String, force: Bool) async {
        guard let session = sessions[key] else { return }
        async let s = session.load("schedule", force: force)
        async let b = session.load("scoreboard", force: force)
        async let st = session.load("standings", force: force)
        _ = await (s, b, st)
    }

    var liveCount: Int {
        orderedTeams.filter { team in
            guard let session = session(for: team),
                  let next = session.homeUpcomingGames(limit: 1).first else { return false }
            return next.isLive && session.homeGameIsFresh(next)
        }.count
    }

    var todayCount: Int {
        let now = Date()
        let cal = Calendar.current
        return orderedTeams.filter { team in
            guard let session = session(for: team),
                  let next = session.homeUpcomingGames(limit: 1).first else { return false }
            return cal.isDate(next.date, inSameDayAs: now) || (next.isLive && session.homeGameIsFresh(next))
        }.count
    }

    private func sortedTeams(_ teams: [NBATeam]) -> [NBATeam] {
        let now = Date()
        return teams.sorted { lhs, rhs in
            let lSess = sessions[LabFavorites.key(lhs)]
            let rSess = sessions[LabFavorites.key(rhs)]
            let lGame = lSess?.homeUpcomingGames(limit: 1).first
            let rGame = rSess?.homeUpcomingGames(limit: 1).first
            let lLive = lGame.map { $0.isLive && (lSess?.homeGameIsFresh($0) ?? false) } ?? false
            let rLive = rGame.map { $0.isLive && (rSess?.homeGameIsFresh($0) ?? false) } ?? false
            let lk = MyTeamsSorting.rank(team: lhs, featuredGame: lGame, isLive: lLive, now: now)
            let rk = MyTeamsSorting.rank(team: rhs, featuredGame: rGame, isLive: rLive, now: now)
            if lk.bucket != rk.bucket { return lk.bucket < rk.bucket }
            if lk.time != rk.time { return lk.time < rk.time }
            if lk.leagueIndex != rk.leagueIndex { return lk.leagueIndex < rk.leagueIndex }
            return lk.name < rk.name
        }
    }

    private func persistWidgetSnapshot() {
        let now = Date()
        let items: [MyTeamWidgetItem] = orderedTeams.map { team in
            let session = sessions[LabFavorites.key(team)]
            let standing = session?.standing
            let record = standing.map { team.sport.record($0, omitZeroTies: true) }
            let rankLabel = standing.map { "#\($0.rank) \(team.conference)" }
            let next = session?.homeUpcomingGames(limit: 1).first
            let isLive = next.map { $0.isLive && (session?.homeGameIsFresh($0) ?? false) } ?? false
            let opponent = next?.opponent(team.id)
            let isHome = next.map { $0.home.teamID == team.id } ?? true
            let teamSide = next.map { $0.home.teamID == team.id ? $0.home : $0.away }
            let lastFinal = session?.homeFinalGames.last
            var lastLabel: String?
            var lastWon: Bool?
            if let last = lastFinal {
                let mySide = last.home.teamID == team.id ? last.home : last.away
                let oppSide = last.opponent(team.id)
                if let myPts = mySide.score, let oppPts = oppSide.score {
                    let won = myPts > oppPts
                    lastWon = won
                    lastLabel = "\(won ? "W" : "L") \(myPts)–\(oppPts) \(last.home.teamID == team.id ? "vs" : "@") \(oppSide.abbreviation)"
                }
            }
            return MyTeamWidgetItem(
                key: LabFavorites.key(team),
                sport: team.sport.rawValue,
                teamID: team.id,
                teamName: team.fullName,
                abbreviation: team.abbreviation,
                primaryHex: team.color,
                alternateHex: team.alternateColor,
                record: record,
                rankLabel: rankLabel,
                isLive: isLive,
                statusLabel: next.flatMap {
                    let trimmed = $0.status.trimmingCharacters(in: .whitespacesAndNewlines)
                    return trimmed.isEmpty ? nil : trimmed
                },
                opponentAbbr: opponent?.abbreviation,
                opponentName: opponent?.name,
                isHome: isHome,
                teamScore: teamSide?.score,
                opponentScore: opponent?.score,
                gameDate: next?.date,
                broadcast: next?.broadcast,
                lastResultLabel: lastLabel,
                lastResultWon: lastWon,
                updatedAt: now
            )
        }
        MyTeamsSnapshotBridge.save(MyTeamsWidgetSnapshot(generatedAt: now, teams: items))
        HubBallLiveActivityManager.shared.reloadWidgets()

        #if canImport(ActivityKit)
        // Refresh any already-pinned Live Activities with the latest score.
        for team in orderedTeams {
            guard let session = sessions[LabFavorites.key(team)],
                  let next = session.homeUpcomingGames(limit: 1).first,
                  HubBallLiveActivityManager.shared.hasActiveActivity(for: next.id) else { continue }
            Task {
                await HubBallLiveActivityManager.shared.startOrUpdate(game: next, sport: team.sport)
            }
        }
        #endif
    }
}
