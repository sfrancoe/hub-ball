import Foundation
import Observation

@MainActor @Observable final class NBASection<Value: Codable & Sendable> {
    private var storedValue: Value?
    var value: Value? {
        get {
            _ = validityRevision
            if requiresValidity && validity == nil { return nil }
            if let validity, !validity.isUsable(at: now()) { return nil }
            return storedValue
        }
        set { storedValue = newValue }
    }
    var updated: Date?
    var error: String?
    var loading = false
    var savedSnapshot = false
    private(set) var validity: LabStatsValidity?
    private var validityRevision = 0
    @ObservationIgnored private var deadlineTask: Task<Void, Never>?
    private let cache: NBAFileCache
    private let requiresValidity: Bool
    private let expectedTeamID: Int?
    private let now: () -> Date
    private var restored = false
    nonisolated struct Saved: Codable, Sendable {
        let date: Date
        let value: Value
        var validity: LabStatsValidity? = nil
    }
    var isFresh: Bool {
        _ = validityRevision
        guard !savedSnapshot, error == nil else { return false }
        if let validity { return validity.isFresh(at: now()) }
        return !requiresValidity && updated.map { now().timeIntervalSince($0) < 60 } == true
    }
    var validityMessage: String? {
        _ = validityRevision
        if let message = validity?.message(at: now()) { return message }
        if requiresValidity && savedSnapshot && value != nil { return "Saved update. Checking for the latest…" }
        return nil
    }
    init(key: String, directory: URL? = nil, requiresValidity: Bool = false, expectedTeamID: Int? = nil, now: @escaping () -> Date = { .now }) {
        cache = NBAFileCache(name: "nba-\(key).json", directory: directory)
        self.requiresValidity = requiresValidity; self.expectedTeamID = expectedTeamID; self.now = now
    }
    private func accept(_ saved: Saved) -> Bool {
        if requiresValidity && saved.validity == nil { return false }
        if let expectedTeamID, saved.validity?.teamID != expectedTeamID { return false }
        if let metadata = saved.validity { return metadata.isUsable(at: now()) }
        return (0..<(7 * 86400)).contains(now().timeIntervalSince(saved.date))
    }
    private func watchDeadlines() {
        deadlineTask?.cancel()
        guard let validity else { return }
        // One-shot presentation invalidations; these never issue a network request.
        let deadlines = [validity.freshUntil, validity.usableUntil]
        deadlineTask = Task { [weak self] in
            for deadline in deadlines {
                guard let delay = self.map({ deadline.timeIntervalSince($0.now()) }) else { return }
                do { try await Task.sleep(for: .seconds(max(0, delay))) } catch { return }
                self?.validityRevision += 1
            }
        }
    }
    func restore(initialSnapshot: (() async -> Saved?)? = nil) async {
        if !restored {
            restored = true
            if let data = await cache.read(), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
                if accept(saved) {
                    storedValue = saved.value; updated = saved.validity?.fetched ?? saved.date
                    validity = saved.validity; savedSnapshot = true; watchDeadlines()
                } else if let metadata = saved.validity, expectedTeamID == nil || metadata.teamID == expectedTeamID {
                    validity = metadata
                }
            }
        }
        if value == nil, let saved = await initialSnapshot?(), accept(saved) {
            storedValue = saved.value; updated = saved.validity?.fetched ?? saved.date
            validity = saved.validity; savedSnapshot = true; watchDeadlines()
        }
    }
    /// Present a validated partial download without declaring the refresh complete.
    /// Its snapshot can survive an interrupted first download; missing columns stay missing.
    func showProgress(_ saved: Saved) async {
        guard accept(saved) else { return }
        storedValue = saved.value; updated = saved.validity?.fetched ?? saved.date; savedSnapshot = true
        validity = saved.validity; watchDeadlines()
        if let data = try? JSONEncoder().encode(saved) { await cache.write(data) }
    }
    func load(observedAt: (() async -> Date?)? = nil, validityAt: (() async -> LabStatsValidity?)? = nil,
              initialSnapshot: (() async -> Saved?)? = nil, _ fetch: () async throws -> Value) async -> Bool {
        guard !loading else { return false }
        loading = true
        defer { loading = false }
        await restore(initialSnapshot: initialSnapshot)
        do {
            let newValue = try await fetch()
            try Task.checkCancellation()
            let metadata = await validityAt?()
            guard !(requiresValidity && metadata == nil), metadata?.isUsable(at: now()) != false,
                  expectedTeamID == nil || metadata?.teamID == expectedTeamID else { throw LabStatsError.unavailable }
            storedValue = newValue; validity = metadata
            let observed = await observedAt?()
            updated = metadata?.fetched ?? observed ?? now(); error = nil; savedSnapshot = false
            watchDeadlines()
            if let data = try? JSONEncoder().encode(Saved(date: updated!, value: newValue, validity: metadata)) { await cache.write(data) }
            return true
        } catch {
            if !APIError.isCancellation(error) {
                if let social = error as? SocialFeedError {
                    self.error = social.message
                } else if let bdl = error as? BDLError {
                    self.error = (bdl.errorDescription ?? "BALLDONTLIE is unavailable.") + (value == nil ? "" : " Showing the last saved update.")
                } else {
                    self.error = value == nil ? "Couldn't load this section. Pull to retry." : "Refresh unavailable. Showing the last saved update."
                }
            }
            return false
        }
    }
}

@MainActor @Observable final class NBASession {
    let team: NBATeam
    var sport: LabSport { team.sport }
    let scheduler = RefreshScheduler()
    private let screenService: HubStatsTransport?
    private var visiblePage = "today"
    let schedule: NBASection<NBASchedule>
    let scoreboard: NBASection<[NBAGame]>
    var gamesDate = Calendar.current.startOfDay(for: Date())
    var gamesDay: NBASection<[NBAGame]>
    let standings: NBASection<[NBAStanding]>
    let stats: NBASection<[NBAStat]>
    let roster: NBASection<[BDLPlayer]>
    let rosterStats: NBASection<[Int: BDLCareerLine]>
    let playerProvider: BDLPlayers
    let nhlRoster: NBASection<[NHLPlayer]>
    let nhlRosterStats: NBASection<[Int: NHLSeasonLine]>
    let nhlPlayerProvider: NHLPlayers
    let mlbRoster: NBASection<[MLBPlayer]>
    let mlbRosterStats: NBASection<[Int: MLBSeasonLine]>
    let mlbPlayerProvider: MLBPlayers
    let nflRoster: NBASection<[NFLPlayer]>
    let nflRosterStats: NBASection<[Int: NFLSeasonLine]>
    let nflPlayerProvider: NFLPlayers
    let fantasy: NBASection<NFLFantasySnapshot>
    private var liveFantasyGames: [NFLFantasyLiveGame] = []
    private var liveFantasyVersion: String?
    private var fantasyChecked: Date?
    private var fantasyVersion: String?
    private(set) var fantasyWithEstimates: NFLFantasySnapshot?
    var displayedFantasy: NFLFantasySnapshot? { fantasyWithEstimates ?? fantasy.value }
    private let fantasyProvider: NFLFantasyProvider
    let teamLeaders: NBASection<NBALeaders>
    let seasonThreePointers: NBASection<NBALeaders>
    let leagueLeaders: NBASection<NBALeaders>
    let conferenceLeaders: NBASection<NBALeaders>
    let news: NBASection<[NBANewsItem]>
    let newspapers: [NBANewspaperSection]
    let localPress: [LabPressSection]
    private let pressProvider: LabPressProvider
    private let newspaperProvider: NBANewspaperProvider
    let social: NBASection<NBASocialFeed>
    private let socialProvider = NBASocialSnapshotProvider()
    private let provider: any NBADataProvider
    private let scheduleSnapshotCache: NBAFileCache
    private var scheduleRestoreTask: Task<Void, Never>?
    private let standingsSnapshotCache: NBAFileCache
    private var standingsRestoreTask: Task<Void, Never>?
    private var leadersRestoreTask: Task<Void, Never>?
    private var selectedLeadersRestoreTask: Task<Void, Never>?
    private let teamLeadersSnapshotCache: NBAFileCache
    private let leagueLeadersSnapshotCache: NBAFileCache
    var usesBDL: Bool { provider is BDLProvider || provider is BDLNFLProvider || provider is BDLMLBProvider || provider is BDLNHLProvider }
    var usesNBABDL: Bool { provider is BDLProvider }
    private var cachePrefix: String { provider.snapshotCacheNamespace ?? (sharedStats != nil && sport == .nba ? sharedStats!.cacheNamespace : provider is BDLNHLProvider ? "nhl-bdl-v1-" : provider is BDLMLBProvider ? "mlb-bdl-v1-" : provider is BDLNFLProvider ? "nfl-bdl-v1-" : usesBDL ? "bdl-v1-" : "\(sport.key)-") }
    private var bdlLeadersLoading = false
    private let sharedStats: LabStatsTransport?
    private var boxes: [String: NBASection<NBABoxScore>] = [:]
    init(team: NBATeam, provider: (any NBADataProvider)? = nil, newspaperProvider: NBANewspaperProvider = NBANewspaperProvider(), pressProvider: LabPressProvider = LabPressProvider(), newsCacheDirectory: URL? = nil, leaderCacheDirectory: URL? = nil, scheduleCacheDirectory: URL? = nil, standingsCacheDirectory: URL? = nil, playerProvider: BDLPlayers = .forLab, nflPlayerProvider: NFLPlayers = .forLab, mlbPlayerProvider: MLBPlayers = .forLab, nhlPlayerProvider: NHLPlayers = .forLab, sharedStats: LabStatsTransport? = nil, fantasyProvider: NFLFantasyProvider = .shared, screenService: HubStatsTransport? = nil) {
        self.sharedStats = sharedStats ?? (LabStatsConfiguration.enabled && team.sport == .nba ? .shared : nil)
        self.screenService = screenService ?? (provider == nil && HubStatsConfiguration.enabled ? .shared : nil)
        self.team = team
        self.playerProvider = playerProvider
        self.nflPlayerProvider = nflPlayerProvider
        self.fantasyProvider = fantasyProvider
        fantasy = NBASection(key: (fantasyProvider.snapshotCacheNamespace ?? "") + "nfl-fantasy-v1-\(BDLNFLParse.season())", directory: leaderCacheDirectory, requiresValidity: fantasyProvider.snapshotCacheNamespace != nil)
        self.nhlPlayerProvider = nhlPlayerProvider
        nhlRoster = NBASection(key: nhlPlayerProvider.client.cacheName("nhl-bdl-roster-v1-\(BDLNHLParse.season())-\(team.id)"), directory: nhlPlayerProvider.directory, requiresValidity: nhlPlayerProvider.client.sharedCacheNamespace != nil)
        nhlRosterStats = NBASection(key: nhlPlayerProvider.client.cacheName("nhl-bdl-player-totals-v1-\(BDLNHLParse.season())-\(team.id)"), directory: nhlPlayerProvider.directory, requiresValidity: nhlPlayerProvider.client.sharedCacheNamespace != nil)
        self.mlbPlayerProvider = mlbPlayerProvider
        mlbRoster = NBASection(key: mlbPlayerProvider.client.cacheName("mlb-bdl-roster-v1-\(team.id)"), directory: mlbPlayerProvider.directory, requiresValidity: mlbPlayerProvider.client.sharedCacheNamespace != nil)
        mlbRosterStats = NBASection(key: mlbPlayerProvider.client.cacheName("mlb-bdl-player-totals-v1-\(BDLMLBParse.season())-\(team.id)"), directory: mlbPlayerProvider.directory, requiresValidity: mlbPlayerProvider.client.sharedCacheNamespace != nil)
        roster = NBASection(key: playerProvider.client.cacheName("bdl-roster-v2-\(team.id)"), directory: playerProvider.directory, requiresValidity: playerProvider.client.sharedCacheNamespace != nil)
        rosterStats = NBASection(key: playerProvider.client.cacheName("bdl-player-averages-v1-\(BDLParse.season())"), directory: playerProvider.directory, requiresValidity: playerProvider.client.sharedCacheNamespace != nil)
        nflRoster = NBASection(key: nflPlayerProvider.client.cacheName("nfl-bdl-roster-v1-\(team.id)"), directory: nflPlayerProvider.directory, requiresValidity: nflPlayerProvider.client.sharedCacheNamespace != nil)
        nflRosterStats = NBASection(key: nflPlayerProvider.client.cacheName("nfl-bdl-player-totals-v1-\(BDLNFLParse.season())-\(team.id)"), directory: nflPlayerProvider.directory, requiresValidity: nflPlayerProvider.client.sharedCacheNamespace != nil)
        #if HUB_NBA_PROTOTYPE || HUB_FOUR_SPORTS
        if let provider { self.provider = provider }
        else if team.sport == .nba {
            #if HUB_NBA_PROTOTYPE && DEBUG
            if ProcessInfo.processInfo.environment["NBA_UI_PLAYERS_FIXTURE"] != nil { self.provider = BDLProvider(client: playerProvider.client) }
            else { self.provider = BDLProvider.shared }
            #else
            self.provider = BDLProvider.shared
            #endif
        }
        else if team.sport == .nhl { self.provider = BDLNHLProvider.shared }
        else if team.sport == .mlb { self.provider = BDLMLBProvider.shared }
        else if team.sport == .nfl { self.provider = BDLNFLProvider.shared }
        else { self.provider = ESPNResearchProvider(sport: team.sport) }
        #else
        self.provider = provider ?? ESPNResearchProvider(sport: team.sport)
        #endif
        let requiresSharedValidity = self.sharedStats != nil || self.provider.snapshotCacheNamespace != nil
        let prefix = self.provider.snapshotCacheNamespace ?? (self.sharedStats != nil && team.sport == .nba ? self.sharedStats!.cacheNamespace : self.provider is BDLNHLProvider ? "nhl-bdl-v1-" : self.provider is BDLMLBProvider ? "mlb-bdl-v1-" : self.provider is BDLNFLProvider ? "nfl-bdl-v1-" : self.provider is BDLProvider ? "bdl-v1-" : team.sport == .nba ? "" : "\(team.sport.key)-")
        self.newspaperProvider = newspaperProvider
        self.pressProvider = pressProvider
        localPress = (LabNewsConfiguration.configuration(for: team)?.sources ?? []).map {
            LabPressSection(team: team, source: $0, directory: newsCacheDirectory)
        }
        newspapers = (team.newsSources ?? []).map { NBANewspaperSection(team: team, source: $0) }
        schedule = NBASection(key: "\(prefix)schedule-\(team.id)", directory: self.sharedStats != nil ? leaderCacheDirectory : scheduleCacheDirectory, requiresValidity: requiresSharedValidity, expectedTeamID: self.sharedStats?.teamID)
        scheduleSnapshotCache = NBAFileCache(name: "nba-\(prefix)schedule-\(team.id).json", directory: scheduleCacheDirectory)
        scoreboard = NBASection(key: "\(prefix)scoreboard", directory: self.sharedStats != nil ? leaderCacheDirectory : nil, requiresValidity: requiresSharedValidity, expectedTeamID: self.sharedStats?.teamID)
        gamesDay = NBASection(key: "\(prefix)games-day-\(Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970))", directory: self.sharedStats != nil ? leaderCacheDirectory : nil, requiresValidity: requiresSharedValidity, expectedTeamID: self.sharedStats?.teamID)
        standings = NBASection(key: "\(prefix)standings", directory: self.sharedStats != nil ? leaderCacheDirectory : standingsCacheDirectory, requiresValidity: requiresSharedValidity, expectedTeamID: self.sharedStats?.teamID)
        standingsSnapshotCache = NBAFileCache(name: "nba-\(prefix)standings.json", directory: standingsCacheDirectory)
        stats = NBASection(key: "\(prefix)stats-\(team.id)", requiresValidity: requiresSharedValidity)
        teamLeaders = NBASection(key: "\(prefix)leaders-table-v2-\(team.id)", directory: leaderCacheDirectory, requiresValidity: requiresSharedValidity, expectedTeamID: self.sharedStats?.teamID)
        seasonThreePointers = NBASection(key: "\(prefix)season-threes-\(team.id)", directory: self.sharedStats != nil ? leaderCacheDirectory : nil, requiresValidity: requiresSharedValidity, expectedTeamID: self.sharedStats?.teamID)
        leagueLeaders = NBASection(key: "\(prefix)leaders-table-v2-league", directory: leaderCacheDirectory, requiresValidity: requiresSharedValidity, expectedTeamID: self.sharedStats?.teamID)
        teamLeadersSnapshotCache = NBAFileCache(name: "nba-\(prefix)leaders-table-v2-\(team.id).json", directory: leaderCacheDirectory)
        leagueLeadersSnapshotCache = NBAFileCache(name: "nba-\(prefix)leaders-table-v2-league.json", directory: leaderCacheDirectory)
        conferenceLeaders = NBASection(key: "\(prefix)leaders-table-v2-conference-\(team.conference)", directory: leaderCacheDirectory, requiresValidity: requiresSharedValidity, expectedTeamID: self.sharedStats?.teamID)
        news = NBASection(key: "\(prefix)news-summary-v2-\(team.id)", directory: newsCacheDirectory)
        social = NBASection(key: "\(prefix)social-\(team.id)")
        for section in ["schedule", "scoreboard", "games-day", "standings", "stats", "leaders", "conference-leaders", "news", "social", "players", "player-stats", "fantasy", "fantasy-live"] {
            scheduler.register(section, isLive: { [weak self] in
                if section == "fantasy-live" {
                    return self?.liveFantasyGames.contains { $0.game.state == "in_progress" } == true
                }
                if section == "games-day" { return self?.gamesDay.value?.contains(where: \.isLive) == true }
                if section == "social" {
                    guard let self else { return false }
                    return self.socialGameIsLive
                }
                guard ["scoreboard", "schedule"].contains(section), let self else { return false }
                return self.scoreboard.value?.contains(where: \.isLive) == true
                    || self.homeScheduleGames.contains { $0.isLive || $0.awaitsScore(at: .now) }
            }) { [weak self] in await self?.load(section) ?? false }
        }
        if self.sharedStats == nil {
            Task { [weak self] in await self?.restoreSchedule() }
            Task { [weak self] in await self?.restoreStandings() }
            if let bdl = self.provider as? BDLProvider {
                Task { [weak self] in await self?.restoreSelectedBDLLeaders(provider: bdl) }
            }
            if let nhl = self.provider as? BDLNHLProvider {
                Task { [weak self] in await self?.restoreNHLLeaders(provider: nhl) }
            }
        }
    }
    /// A live game elsewhere in the league must not speed up this team's X feed.
    private var socialGameIsLive: Bool {
        Self.selectedTeamHasLiveGame(
            teamID: team.id,
            scoreboard: scoreboard.isFresh ? scoreboard.value : nil,
            schedule: schedule.isFresh ? schedule.value?.games : nil
        )
    }

    static func selectedTeamHasLiveGame(teamID: String, scoreboard: [NBAGame]?, schedule: [NBAGame]?) -> Bool {
        let current = scoreboard ?? []
        let scoreboardIDs = Set(current.map(\.id))
        let scheduleOnly = (schedule ?? []).filter { !scoreboardIDs.contains($0.id) }
        return (current + scheduleOnly).contains {
            $0.isLive && !$0.completed && ($0.home.teamID == teamID || $0.away.teamID == teamID)
        }
    }

    var standing: NBAStanding? { standings.value?.first { $0.id == team.id } }
    var latest: NBAGame? {
        scoreboard.value?.first { ($0.home.teamID == team.id || $0.away.teamID == team.id) && $0.isLive }
        ?? schedule.value?.games.last(where: \.isFinal)
    }
    var upcoming: [NBAGame] { schedule.value?.games.filter { !$0.completed && ($0.isLive || $0.date > Date().addingTimeInterval(-6 * 3600)) } ?? [] }
    var homeUpcomingGames: [NBAGame] { homeUpcomingGames(limit: 3) }
    func homeUpcomingGames(limit: Int) -> [NBAGame] {
        Self.homeUpcoming(homeScheduleGames, limit: limit)
    }
    var homeFinalGames: [NBAGame] {
        homeScheduleGames.filter(\.isFinal).sorted { $0.date < $1.date }
    }
    private var homeScheduleGames: [NBAGame] {
        Self.mergeSchedule(schedule.value?.games ?? [], scoreboard: scoreboard.value ?? [], teamID: team.id)
    }
    static func mergeSchedule(_ games: [NBAGame], scoreboard: [NBAGame], teamID: String? = nil) -> [NBAGame] {
        let current = Dictionary(scoreboard.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let merged = games.map { game in
            guard !game.completed, let update = current[game.id],
                  update.home.teamID == game.home.teamID, update.away.teamID == game.away.teamID,
                  update.isLive || update.isFinal || update.isOffSchedule else { return game }
            return update
        }
        guard let teamID else { return merged }
        let scheduledIDs = Set(games.map(\.id))
        return merged + current.values.filter {
            !scheduledIDs.contains($0.id) && ($0.home.teamID == teamID || $0.away.teamID == teamID)
        }
    }
    func homeGameIsFresh(_ game: NBAGame) -> Bool {
        if scoreboard.value?.contains(where: { $0.id == game.id && $0.isLive && $0.home.teamID == game.home.teamID && $0.away.teamID == game.away.teamID }) == true {
            return scoreboard.isFresh
        }
        return sharedStats == nil && schedule.isFresh
    }
    static func homeUpcoming(_ games: [NBAGame], now: Date = .now, limit: Int = 3) -> [NBAGame] {
        Array(games.filter { !$0.completed && !$0.isOffSchedule && ($0.isLive || $0.date >= now || $0.awaitsScore(at: now)) }
            .sorted { lhs, rhs in
                if lhs.isLive != rhs.isLive { return lhs.isLive }
                return lhs.date < rhs.date
            }.prefix(max(0, limit)))
    }
    /// Publish saved team games before refresh scheduling or provider request pacing.
    private func restoreSchedule() async {
        if let task = scheduleRestoreTask { await task.value; return }
        let task = Task { [schedule, provider, team, scheduleSnapshotCache] in
            await schedule.restore(initialSnapshot: {
                guard let saved = try? await provider.cachedSchedule(team: team.id) else { return nil }
                let snapshot = NBASection<NBASchedule>.Saved(date: saved.date, value: saved.value)
                if let data = try? JSONEncoder().encode(snapshot) { await scheduleSnapshotCache.write(data) }
                return snapshot
            })
        }
        scheduleRestoreTask = task
        await task.value
    }
    /// Warm the compact league snapshot independently of any network refresh.
    private func restoreStandings() async {
        if let task = standingsRestoreTask { await task.value; return }
        let task = Task { [standings, provider, standingsSnapshotCache] in
            await standings.restore(initialSnapshot: {
                guard let saved = try? await provider.cachedStandings() else { return nil }
                let snapshot = NBASection<[NBAStanding]>.Saved(date: saved.date, value: saved.value)
                if let data = try? JSONEncoder().encode(snapshot) { await standingsSnapshotCache.write(data) }
                return snapshot
            })
        }
        standingsRestoreTask = task
        await task.value
    }
    func jobs(_ screen: String) -> [String] {
        switch screen {
        case "today": return ["schedule", "scoreboard", "standings", "leaders"]
        case "games":
            return (leagueCalendarVisible ? ["games-day"] : ["schedule", "scoreboard"]) + (sport == .nfl ? ["standings"] : [])
        case "fantasy":
            guard sport == .nfl else { return [] }
            return screenService == nil ? ["fantasy"] : ["fantasy", "fantasy-live"]
        case "stats": return fullRosterVisible ? ["leaders", "players"] : ["leaders", "conference-leaders"]
        case "home-reading":
            #if HUB_TESTFLIGHT_X_FEEDS
            return team.hasSocialSource ? ["news", "social"] : ["news"]
            #else
            return ["news"]
            #endif
        case "social":
            guard !NBASocial.opensTeamOnX && team.hasSocialSource else { return [] }
            #if HUB_TESTFLIGHT_X_FEEDS
            return ["social", "scoreboard"]
            #else
            return ["social"]
            #endif
        default: return [screen]
        }
    }
    func visible(_ screen: String, _ value: Bool) {
        if NBAPage(rawValue: screen) != nil {
            if value { visiblePage = screen }
            else if visiblePage == screen { visiblePage = "" }
        }
        scheduler.setVisible(value, observer: screen, jobs: jobs(screen))
    }
    private(set) var leagueCalendarVisible = false
    private(set) var weeklyLeagueCalendar = false
    func setLeagueCalendarVisible(_ visible: Bool, weekly: Bool = false) {
        if weeklyLeagueCalendar != weekly {
            weeklyLeagueCalendar = weekly
            gamesDay = NBASection(key: "\(cachePrefix)games-\(weekly ? "week" : "day")-\(Int(gamesDate.timeIntervalSince1970))", requiresValidity: sharedStats != nil || provider.snapshotCacheNamespace != nil, expectedTeamID: sharedStats?.teamID)
        }
        guard visible != leagueCalendarVisible else { return }
        scheduler.setVisible(false, observer: "games", jobs: jobs("games"))
        leagueCalendarVisible = visible
        if visiblePage == "games" { scheduler.setVisible(true, observer: "games", jobs: jobs("games")) }
    }
    private(set) var fullRosterVisible = false
    func setRosterVisible(_ roster: Bool) {
        guard fullRosterVisible != roster else { return }
        scheduler.setVisible(false, observer: "stats", jobs: jobs("stats"))
        fullRosterVisible = roster
        if visiblePage == "stats" { scheduler.setVisible(true, observer: "stats", jobs: jobs("stats")) }
    }
    func refresh(_ screen: String) async {
        let sharedHome = sharedStats != nil && sport == .nba && screen == "today"
        if sharedHome {
            do { try await sharedStats?.refreshHome() }
            catch {
                if !APIError.isCancellation(error) {
                    for section in ["schedule", "scoreboard", "standings", "leaders"] {
                        let message = "Refresh unavailable. Showing the last saved update."
                        switch section {
                        case "schedule": schedule.error = message
                        case "scoreboard": scoreboard.error = message
                        case "standings": standings.error = message
                        default: teamLeaders.error = message
                        }
                    }
                }
                return
            }
        }
        await withTaskGroup(of: Void.self) { group in
            let refreshJobs = jobs(screen)
            for job in refreshJobs { group.addTask { _ = await self.load(job, force: !sharedHome) } }
        }
    }
    @discardableResult func load(_ job: String, force: Bool = false) async -> Bool {
        guard let service = screenService, let path = screenPath(for: job) else { return await loadSection(job, force: force) }
        if job == "fantasy-live" {
            do {
                let document = try await service.refreshScreen(path, force: force)
                try Task.checkCancellation()
                try applyLiveFantasy(document)
                return true
            } catch {
                if !Task.isCancelled, liveFantasyVersion == nil, let saved = await service.savedScreen(path) {
                    try? applyLiveFantasy(saved)
                }
                return false
            }
        }
        if job == "fantasy" {
            await fantasy.restore()
            if fantasyWithEstimates == nil, !liveFantasyGames.isEmpty {
                fantasyWithEstimates = fantasy.value?.including(liveFantasyGames)
            }
            if !force, let checked = fantasyChecked, Date().timeIntervalSince(checked) < 120 { return true }
            do {
                let document = try await service.refreshScreen(path, force: force)
                try Task.checkCancellation()
                let version = document["generatedAt"].string
                if fantasyVersion == version { fantasyChecked = Date(); return true }
                let loaded = await HubStatsTransport.$currentScreen.withValue(document) { await loadSection(job, force: true) }
                if loaded {
                    fantasyChecked = Date()
                    fantasyVersion = version
                    fantasyWithEstimates = liveFantasyGames.isEmpty ? nil : fantasy.value?.including(liveFantasyGames)
                }
                return loaded
            } catch {
                if fantasy.value != nil || APIError.isCancellation(error) { return fantasy.value != nil }
                if let saved = await service.savedScreen(path) {
                    let loaded = await HubStatsTransport.$currentScreen.withValue(saved) { await loadSection(job, force: true) }
                    if loaded, !liveFantasyGames.isEmpty { fantasyWithEstimates = fantasy.value?.including(liveFantasyGames) }
                    return loaded
                }
                return false
            }
        }
        // Restore the rendered projection before any large file decode or network wait.
        switch job {
        case "schedule": await schedule.restore()
        case "scoreboard": await scoreboard.restore()
        case "games-day": await gamesDay.restore()
        case "standings": await standings.restore()
        case "stats": await stats.restore()
        case "leaders": await teamLeaders.restore()
        case "conference-leaders": await conferenceLeaders.restore(); await leagueLeaders.restore()
        default: break
        }
        let saved = await service.savedScreen(path)
        var displayed = false
        if let saved {
            displayed = await HubStatsTransport.$currentScreen.withValue(saved) { await loadSection(job, force: true) }
        }
        do {
            let current = try await service.refreshScreen(path, force: force)
            try Task.checkCancellation()
            if displayed, saved?["generatedAt"].string == current["generatedAt"].string { return true }
            return await HubStatsTransport.$currentScreen.withValue(current) { await loadSection(job, force: true) }
        } catch {
            if displayed || APIError.isCancellation(error) { return displayed }
            return await HubStatsTransport.$currentScreen.withValue(.null) { await loadSection(job, force: false) }
        }
    }

    private func applyLiveFantasy(_ document: NBAJSON) throws {
        let version = document["sections"]["fantasy-live"]["generation"].string
        guard liveFantasyVersion != version else { return }
        liveFantasyGames = try NFLFantasyLiveGame.parse(document, season: BDLNFLParse.season(), now: Date())
        liveFantasyVersion = version
        fantasyWithEstimates = liveFantasyGames.isEmpty ? nil : fantasy.value?.including(liveFantasyGames)
    }

    private func screenPath(for job: String) -> String? {
        guard let teamID = HubScreenFiles.providerID(team) else { return nil }
        let name: String
        switch job {
        case "standings" where visiblePage == "standings" || (visiblePage == "games" && leagueCalendarVisible): name = "standings"
        case "games-day" where weeklyLeagueCalendar: name = "fantasy"
        case "games-day": name = "scoreboard/" + BDLNFLParse.day(Calendar.current.startOfDay(for: gamesDate))
        case "players", "player-stats": name = "teams/\(teamID)/players"
        case "fantasy", "fantasy-live": name = job
        case "leaders" where visiblePage == "stats" && fullRosterVisible: name = "teams/\(teamID)/players"
        case "leaders", "conference-leaders", "stats": name = visiblePage == "stats" ? "stats" : "teams/\(teamID)/home"
        case "standings", "schedule", "scoreboard": name = "teams/\(teamID)/home"
        default: return nil
        }
        return HubScreenFiles.path(sport: sport, screen: name)
    }

    private func loadSection(_ job: String, force: Bool) async -> Bool {
        if job == "schedule", sharedStats == nil { await restoreSchedule() }
        if job == "standings", sharedStats == nil {
            await restoreStandings()
            // A restored shared table still needs its first check in this session.
            if !force, standings.value != nil, standings.validity == nil || standings.isFresh,
               let observed = standings.updated, (0..<300).contains(Date().timeIntervalSince(observed)) { return true }
        }
        #if HUB_NBA_PROTOTYPE
        if ProcessInfo.processInfo.environment["NBA_UI_OFFLINE"] == "1", !(sport == .nba && ProcessInfo.processInfo.environment["NBA_UI_PLAYERS_FIXTURE"] != nil), !["social", "players", "player-stats", "news"].contains(job), !(sport == .nfl && ProcessInfo.processInfo.environment["NFL_UI_FIXTURE"] != nil), !(sport == .mlb && ProcessInfo.processInfo.environment["MLB_UI_FIXTURE"] != nil), !(sport == .nhl && ProcessInfo.processInfo.environment["NHL_UI_FIXTURE"] != nil) {
            // Offline UI runs inspect recorded section snapshots without network.
            if job == "schedule" { await schedule.restore() }
            if job == "standings" { await standings.restore() }
            return false
        }
        #endif
        if job == "fantasy" {
            guard sport == .nfl else { return false }
            await fantasy.restore()
            if !force, fantasy.value?.complete == true, let date = fantasy.updated, Date().timeIntervalSince(date) < 300 { return true }
            let showProgress = fantasyProvider.snapshotCacheNamespace == nil && (fantasy.value == nil || fantasy.value?.complete == false)
            var validity: LabStatsValidity?
            return await fantasy.load(validityAt: { validity }) {
                let result = try await fantasyProvider.fetch(force: force) { [weak self] snapshot in
                    if showProgress { await self?.fantasy.showProgress(.init(date: snapshot.validity?.fetched ?? .now, value: snapshot, validity: snapshot.validity)) }
                }
                validity = result.validity
                return result
            }
        }
        if job == "players" { return await loadRoster(force: force) }
        if job == "player-stats" { return await loadRosterStats(force: force) }
        if let nhl = provider as? BDLNHLProvider, ["schedule", "scoreboard", "games-day", "standings", "leaders", "conference-leaders", "stats"].contains(job) {
            return await loadNHL(job, provider: nhl, force: force)
        }
        if let mlb = provider as? BDLMLBProvider, ["schedule", "scoreboard", "games-day", "standings", "leaders", "conference-leaders", "stats"].contains(job) {
            return await loadMLB(job, provider: mlb, force: force)
        }
        if let nfl = provider as? BDLNFLProvider, ["schedule", "scoreboard", "games-day", "standings", "leaders", "conference-leaders", "stats"].contains(job) {
            return await loadNFL(job, provider: nfl, force: force)
        }
        if let bdl = provider as? BDLProvider, ["schedule", "scoreboard", "games-day", "standings", "leaders", "conference-leaders", "stats"].contains(job) {
            return await loadBDL(job, provider: bdl, force: force)
        }
        switch job {
        case "schedule": return await schedule.load { try await provider.schedule(team: team.id, force: force) }
        case "scoreboard": return await scoreboard.load { try await provider.scoreboard(force: force) }
        case "games-day":
            let date = gamesDate, section = gamesDay
            return await section.load { try await provider.scoreboard(on: date, force: force) }
        case "standings": return await standings.load { try await provider.standings(force: force) }
        case "stats": return await stats.load { try await provider.stats(team: team.id, force: force) }
        case "social":
            guard !NBASocial.opensTeamOnX else { return true }
            if sport == .mlb {
                var observed: Date?
                return await social.load(observedAt: { observed }) {
                    let feed = try await MLBSocialSnapshotProvider().feed(team: team, force: force)
                    observed = feed.generatedDate
                    return feed
                }
            }
            guard team.hasSocialSource else { return true }
            return await social.load { try await socialProvider.feed(team: team, force: force) }
        case "news":
            return await withTaskGroup(of: Bool.self) { group in
                group.addTask { [self] in
                    await news.load {
                        return try await pressProvider.news(team: team, force: force)
                    }
                }
                if let configuration = LabNewsConfiguration.configuration(for: team) {
                    for paper in localPress {
                        group.addTask { [pressProvider] in
                            await paper.section.load { try await pressProvider.feed(configuration: configuration, source: paper.source, force: force) }
                        }
                    }
                }
                var success = true
                for await result in group { success = result && success }
                return success
            }
        case "conference-leaders":
            return await conferenceLeaders.load {
                let teams = sport.teams.filter { $0.conference == team.conference }
                try NBAParse.require(!teams.isEmpty)
                let feeds = try await withThrowingTaskGroup(of: NBALeaders.self, returning: [NBALeaders].self) { group in
                    for member in teams {
                        group.addTask { [provider] in try await provider.leaders(team: member.id, force: force) }
                    }
                    var results: [NBALeaders] = []
                    for try await feed in group { results.append(feed) }
                    return results
                }
                guard let season = feeds.first?.season else { throw URLError(.cannotParseResponse) }
                try NBAParse.require(!season.isEmpty && feeds.allSatisfy { $0.season == season })
                var categories: [NBALeaderCategory] = []
                for (key, short, label) in sport.allLeaderCategories {
                    var unique: [String: NBALeader] = [:]
                    for feed in feeds {
                        guard let category = feed.categories.first(where: { $0.id == key }) else { continue }
                        for player in category.leaders {
                            if let old = unique["\(player.teamID):\(player.id)"], old.value >= player.value { continue }
                            unique["\(player.teamID):\(player.id)"] = player
                        }
                    }
                    let players = unique.values.sorted { lhs, rhs in
                        lhs.value == rhs.value ? lhs.name < rhs.name : lhs.value > rhs.value
                    }
                    categories.append(NBALeaderCategory(id: key, label: label, abbreviation: short, leaders: players))
                }
                return NBALeaders(season: season, categories: categories)
            }
        case "leaders":
            if sport != .nba {
                async let a = teamLeaders.load { try await provider.leaders(team: team.id, force: force) }
                async let b = leagueLeaders.load { try await leagueLeaderFeed(force: force) }
                let results = await (a, b)
                return results.0 && results.1
            }
            async let a = teamLeaders.load { try await provider.leaders(team: team.id, force: force) }
            async let b = leagueLeaders.load { try await leagueLeaderFeed(force: force) }
            async let c = seasonThreePointers.load { try await provider.seasonThreePointers(team: team.id, force: force) }
            let results = await (a, b, c)
            return results.0 && results.1 && results.2
        default: return false
        }
    }
    private func loadRoster(force: Bool) async -> Bool {
        if sport == .nhl { return await loadNHLRoster(force: force) }
        if sport == .mlb { return await loadMLBRoster(force: force) }
        if sport == .nfl { return await loadNFLRoster(force: force) }
        guard sport == .nba else { return true }
        await roster.restore(initialSnapshot: {
            guard let saved = try? await self.playerProvider.cachedRoster(teamID: self.team.id) else { return nil }
            return .init(date: saved.date, value: saved.players, validity: saved.validity)
        })
        #if HUB_NBA_PROTOTYPE && DEBUG
        if ProcessInfo.processInfo.environment["NBA_UI_OFFLINE"] == "1",
           ProcessInfo.processInfo.environment["NBA_UI_PLAYERS_FIXTURE"] == nil { return roster.value != nil }
        #endif
        if !force, roster.value != nil, let updated = roster.updated,
           (0..<86400).contains(Date().timeIntervalSince(updated)) { return true }
        var observed: Date?
        var validity: LabStatsValidity?
        return await roster.load(observedAt: { observed }, validityAt: { validity }) {
            let result = try await self.playerProvider.roster(teamID: self.team.id, force: force)
            observed = result.date
            validity = result.validity
            return result.players
        }
    }

    private func loadRosterStats(force: Bool) async -> Bool {
        if sport == .nhl { return await loadNHLRosterStats(force: force) }
        if sport == .mlb { return await loadMLBRosterStats(force: force) }
        if sport == .nfl { return await loadNFLRosterStats(force: force) }
        guard sport == .nba else { return true }
        await rosterStats.restore(initialSnapshot: {
            guard let saved = try? await self.playerProvider.cachedSeasonStats() else { return nil }
            return .init(date: saved.date, value: saved.stats, validity: saved.validity)
        })
        #if HUB_NBA_PROTOTYPE && DEBUG
        if ProcessInfo.processInfo.environment["NBA_UI_OFFLINE"] == "1",
           ProcessInfo.processInfo.environment["NBA_UI_PLAYERS_FIXTURE"] == nil { return rosterStats.value != nil }
        #endif
        if !force, rosterStats.value != nil, let updated = rosterStats.updated,
           (0..<3600).contains(Date().timeIntervalSince(updated)) { return true }
        var observed: Date?
        var validity: LabStatsValidity?
        return await rosterStats.load(observedAt: { observed }, validityAt: { validity }) {
            let result = try await self.playerProvider.seasonStats(force: force)
            observed = result.date
            validity = result.validity
            return result.stats
        }
    }

    private func loadNFLRoster(force: Bool) async -> Bool {
        await nflRoster.restore(initialSnapshot: {
            guard let saved = try? await self.nflPlayerProvider.cachedRoster(team: self.team.id) else { return nil }
            return .init(date: saved.date, value: saved.players, validity: saved.validity)
        })
        #if HUB_NBA_PROTOTYPE && DEBUG
        if ProcessInfo.processInfo.environment["NBA_UI_OFFLINE"] == "1",
           ProcessInfo.processInfo.environment["NFL_UI_FIXTURE"] == nil { return nflRoster.value != nil }
        #endif
        if !force, nflRoster.value != nil, nflRoster.error == nil, let updated = nflRoster.updated,
           (0..<86400).contains(Date().timeIntervalSince(updated)) { return true }
        var observed: Date?
        var validity: LabStatsValidity?
        return await nflRoster.load(observedAt: { observed }, validityAt: { validity }) {
            let result = try await self.nflPlayerProvider.roster(team: self.team.id, force: force)
            observed = result.date
            validity = result.validity
            return result.players
        }
    }
    private func loadNFLRosterStats(force: Bool) async -> Bool {
        await nflRosterStats.restore(initialSnapshot: {
            guard let saved = try? await self.nflPlayerProvider.cachedStats(team: self.team.id) else { return nil }
            return .init(date: saved.date, value: saved.stats, validity: saved.validity)
        })
        #if HUB_NBA_PROTOTYPE && DEBUG
        if ProcessInfo.processInfo.environment["NBA_UI_OFFLINE"] == "1",
           ProcessInfo.processInfo.environment["NFL_UI_FIXTURE"] == nil { return nflRosterStats.value != nil }
        #endif
        if !force, nflRosterStats.value != nil, nflRosterStats.error == nil, let updated = nflRosterStats.updated,
           (0..<3600).contains(Date().timeIntervalSince(updated)) { return true }
        var observed: Date?
        var validity: LabStatsValidity?
        return await nflRosterStats.load(observedAt: { observed }, validityAt: { validity }) {
            let result = try await self.nflPlayerProvider.stats(team: self.team.id, force: force)
            observed = result.date
            validity = result.validity
            return result.stats
        }
    }

    private func loadMLBRoster(force: Bool) async -> Bool {
        await mlbRoster.restore(initialSnapshot: {
            guard let saved = try? await self.mlbPlayerProvider.cachedRoster(team: self.team.id) else { return nil }
            return .init(date: saved.date, value: saved.players, validity: saved.validity)
        })
        #if HUB_NBA_PROTOTYPE && DEBUG
        if ProcessInfo.processInfo.environment["NBA_UI_OFFLINE"] == "1",
           ProcessInfo.processInfo.environment["MLB_UI_FIXTURE"] == nil { return mlbRoster.value != nil }
        #endif
        if !force, mlbRoster.value != nil, mlbRoster.error == nil, let updated = mlbRoster.updated,
           (0..<86400).contains(Date().timeIntervalSince(updated)) { return true }
        var observed: Date?
        var validity: LabStatsValidity?
        return await mlbRoster.load(observedAt: { observed }, validityAt: { validity }) {
            let result = try await self.mlbPlayerProvider.roster(team: self.team.id, force: force)
            observed = result.date
            validity = result.validity
            return result.players
        }
    }
    private func loadMLBRosterStats(force: Bool) async -> Bool {
        await mlbRosterStats.restore(initialSnapshot: {
            guard let saved = try? await self.mlbPlayerProvider.cachedStats(team: self.team.id) else { return nil }
            return .init(date: saved.date, value: saved.stats, validity: saved.validity)
        })
        #if HUB_NBA_PROTOTYPE && DEBUG
        if ProcessInfo.processInfo.environment["NBA_UI_OFFLINE"] == "1",
           ProcessInfo.processInfo.environment["MLB_UI_FIXTURE"] == nil { return mlbRosterStats.value != nil }
        #endif
        if !force, mlbRosterStats.value != nil, mlbRosterStats.error == nil, let updated = mlbRosterStats.updated,
           (0..<3600).contains(Date().timeIntervalSince(updated)) { return true }
        var observed: Date?
        var validity: LabStatsValidity?
        return await mlbRosterStats.load(observedAt: { observed }, validityAt: { validity }) {
            let result = try await self.mlbPlayerProvider.stats(team: self.team.id, force: force)
            observed = result.date
            validity = result.validity
            return result.stats
        }
    }

    private func loadNHLRoster(force: Bool) async -> Bool {
        await nhlRoster.restore(initialSnapshot: {
            guard let saved = try? await self.nhlPlayerProvider.cachedRoster(team: self.team.id) else { return nil }
            return .init(date: saved.date, value: saved.players, validity: saved.validity)
        })
        #if HUB_NBA_PROTOTYPE && DEBUG
        if ProcessInfo.processInfo.environment["NBA_UI_OFFLINE"] == "1",
           ProcessInfo.processInfo.environment["NHL_UI_FIXTURE"] == nil { return nhlRoster.value != nil }
        #endif
        if !force, nhlRoster.value != nil, nhlRoster.error == nil, let updated = nhlRoster.updated,
           (0..<86400).contains(Date().timeIntervalSince(updated)) { return true }
        var observed: Date?
        var validity: LabStatsValidity?
        return await nhlRoster.load(observedAt: { observed }, validityAt: { validity }) {
            let result = try await self.nhlPlayerProvider.roster(team: self.team.id, force: force)
            observed = result.date
            validity = result.validity
            return result.players
        }
    }
    private func loadNHLRosterStats(force: Bool) async -> Bool {
        await nhlRosterStats.restore(initialSnapshot: {
            guard let saved = try? await self.nhlPlayerProvider.cachedStats(team: self.team.id) else { return nil }
            return .init(date: saved.date, value: saved.stats, validity: saved.validity)
        })
        #if HUB_NBA_PROTOTYPE && DEBUG
        if ProcessInfo.processInfo.environment["NBA_UI_OFFLINE"] == "1",
           ProcessInfo.processInfo.environment["NHL_UI_FIXTURE"] == nil { return nhlRosterStats.value != nil }
        #endif
        if !force, nhlRosterStats.value != nil, nhlRosterStats.error == nil, let updated = nhlRosterStats.updated,
           (0..<3600).contains(Date().timeIntervalSince(updated)) { return true }
        var observed: Date?
        var validity: LabStatsValidity?
        return await nhlRosterStats.load(observedAt: { observed }, validityAt: { validity }) {
            let result = try await self.nhlPlayerProvider.stats(team: self.team.id, force: force)
            observed = result.date
            validity = result.validity
            return result.stats
        }
    }

    private func boxValidity(_ provider: any NBADataProvider, id: String) async -> LabStatsValidity? {
        if let nhl = provider as? BDLNHLProvider { return await nhl.validityAt("box-" + id) }
        if let mlb = provider as? BDLMLBProvider { return await mlb.validityAt("box-" + id) }
        if let nfl = provider as? BDLNFLProvider { return await nfl.validityAt("box-" + id) }
        return await (provider as? BDLProvider)?.validityAt("box-" + id)
    }
    private func boxObservation(_ provider: any NBADataProvider, id: String) async -> Date? {
        if let nhl = provider as? BDLNHLProvider { return await nhl.observedAt("box-" + id) }
        if let mlb = provider as? BDLMLBProvider { return await mlb.observedAt("box-" + id) }
        if let nfl = provider as? BDLNFLProvider { return await nfl.observedAt("box-" + id) }
        return await (provider as? BDLProvider)?.observedAt("box-" + id)
    }
    private func loadNFL(_ job: String, provider: BDLNFLProvider, force: Bool) async -> Bool {
        switch job {
        case "schedule":
            return await schedule.load(observedAt: { await provider.observedAt("schedule-" + self.team.id) }, validityAt: { await provider.validityAt("schedule-" + self.team.id) }, initialSnapshot: {
                guard let saved = try? await provider.cachedSchedule(team: self.team.id) else { return nil }
                return .init(date: saved.date, value: saved.value)
            }) { try await provider.schedule(team: team.id, force: force) }
        case "games-day" where weeklyLeagueCalendar:
            let date = gamesDate, section = gamesDay
            let key = "week-" + String(Int(Calendar.current.startOfDay(for: date).timeIntervalSince1970))
            return await section.load(observedAt: { await provider.observedAt(key) }, validityAt: { await provider.validityAt(key) }) {
                try await provider.leagueWeek(on: date, force: force)
            }
        case "scoreboard", "games-day":
            let date = job == "scoreboard" ? Date() : gamesDate
            let section = job == "scoreboard" ? scoreboard : gamesDay
            let key = "games-" + String(Int(Calendar.current.startOfDay(for: date).timeIntervalSince1970))
            return await section.load(observedAt: { await provider.observedAt(key) }, validityAt: { await provider.validityAt(key) }) { try await provider.scoreboard(on: date, force: force) }
        case "standings":
            return await standings.load(observedAt: { await provider.observedAt("standings") }, validityAt: { await provider.validityAt("standings") }) { try await provider.standings(force: force) }
        case "stats":
            return await stats.load(observedAt: { await provider.observedAt("stats-" + self.team.id) }, validityAt: { await provider.validityAt("stats-" + self.team.id) }) { try await provider.stats(team: team.id, force: force) }
        case "leaders":
            return await teamLeaders.load(observedAt: { await provider.observedAt("leaders-" + self.team.id) }, validityAt: { await provider.validityAt("leaders-" + self.team.id) }, initialSnapshot: {
                guard let saved = await provider.cachedLeaders(team: self.team.id) else { return nil }
                return .init(date: saved.date, value: saved.value)
            }) { try await provider.leaders(team: team.id, force: force) }
        case "conference-leaders":
            await leagueLeaders.restore()
            await conferenceLeaders.restore()
            async let league = leagueLeaders.load(observedAt: { await provider.observedAt("leaders") }, validityAt: { await provider.validityAt("leaders") }) { try await provider.leaders(team: nil, force: force) }
            async let conference = conferenceLeaders.load(observedAt: { await provider.observedAt("leaders") }, validityAt: { await provider.validityAt("leaders") }) {
                await self.conferenceFeed(try await provider.leaders(team: nil, force: force))
            }
            let results = await (league, conference)
            return results.0 && results.1
        default: return true
        }
    }
    private func loadMLB(_ job: String, provider: BDLMLBProvider, force: Bool) async -> Bool {
        switch job {
        case "schedule":
            return await schedule.load(observedAt: { await provider.observedAt("schedule-" + self.team.id) }, validityAt: { await provider.validityAt("schedule-" + self.team.id) }, initialSnapshot: {
                guard let saved = try? await provider.cachedSchedule(team: self.team.id) else { return nil }
                return .init(date: saved.date, value: saved.value)
            }) { try await provider.schedule(team: team.id, force: force) }
        case "scoreboard", "games-day":
            let date = job == "scoreboard" ? Date() : gamesDate
            let section = job == "scoreboard" ? scoreboard : gamesDay
            let key = "games-" + String(Int(Calendar.current.startOfDay(for: date).timeIntervalSince1970))
            return await section.load(observedAt: { await provider.observedAt(key) }, validityAt: { await provider.validityAt(key) }) { try await provider.scoreboard(on: date, force: force) }
        case "standings":
            return await standings.load(observedAt: { await provider.observedAt("standings") }, validityAt: { await provider.validityAt("standings") }) { try await provider.standings(force: force) }
        case "stats":
            return await stats.load(observedAt: { await provider.observedAt("stats-" + self.team.id) }, validityAt: { await provider.validityAt("stats-" + self.team.id) }) { try await provider.stats(team: team.id, force: force) }
        case "leaders":
            return await teamLeaders.load(observedAt: { await provider.observedAt("leaders-" + self.team.id) }, validityAt: { await provider.validityAt("leaders-" + self.team.id) }, initialSnapshot: {
                guard let saved = await provider.cachedLeaders(team: self.team.id) else { return nil }
                return .init(date: saved.date, value: saved.value)
            }) { try await provider.leaders(team: team.id, force: force) }
        case "conference-leaders":
            await leagueLeaders.restore()
            await conferenceLeaders.restore()
            async let league = leagueLeaders.load(observedAt: { await provider.observedAt("leaders") }, validityAt: { await provider.validityAt("leaders") }) { try await provider.leaders(team: nil, force: force) }
            async let conference = conferenceLeaders.load(observedAt: { await provider.observedAt("leaders") }, validityAt: { await provider.validityAt("leaders") }) {
                await self.conferenceFeed(try await provider.leaders(team: nil, force: force))
            }
            let results = await (league, conference)
            return results.0 && results.1
        default: return true
        }
    }
    func restoreNHLLeaders(provider: BDLNHLProvider) async {
        if let task = selectedLeadersRestoreTask { await task.value; return }
        let task = Task {
            await teamLeaders.restore(initialSnapshot: {
                guard let saved = await provider.cachedLeaders(team: self.team.id) else { return nil }
                let snapshot = NBASection<NBALeaders>.Saved(date: saved.date, value: saved.value)
                if let data = try? JSONEncoder().encode(snapshot) { await self.teamLeadersSnapshotCache.write(data) }
                return snapshot
            })
        }
        selectedLeadersRestoreTask = task
        await task.value
    }
    private func loadNHL(_ job: String, provider: BDLNHLProvider, force: Bool) async -> Bool {
        switch job {
        case "schedule":
            return await schedule.load(observedAt: { await provider.observedAt("schedule-" + self.team.id) }, validityAt: { await provider.validityAt("schedule-" + self.team.id) }, initialSnapshot: {
                guard let saved = try? await provider.cachedSchedule(team: self.team.id) else { return nil }
                return .init(date: saved.date, value: saved.value)
            }) { try await provider.schedule(team: team.id, force: force) }
        case "scoreboard", "games-day":
            let date = job == "scoreboard" ? Date() : gamesDate
            let section = job == "scoreboard" ? scoreboard : gamesDay
            let key = "games-" + String(Int(Calendar.current.startOfDay(for: date).timeIntervalSince1970))
            return await section.load(observedAt: { await provider.observedAt(key) }, validityAt: { await provider.validityAt(key) }) { try await provider.scoreboard(on: date, force: force) }
        case "standings":
            return await standings.load(observedAt: { await provider.observedAt("standings") }, validityAt: { await provider.validityAt("standings") }) { try await provider.standings(force: force) }
        case "stats":
            return await stats.load(observedAt: { await provider.observedAt("stats-" + self.team.id) }, validityAt: { await provider.validityAt("stats-" + self.team.id) }) { try await provider.stats(team: team.id, force: force) }
        case "leaders":
            await restoreNHLLeaders(provider: provider)
            // Retain a complete saved table during refresh. Only an empty first
            // visit needs partial columns while the full league download finishes.
            let needsProgress = teamLeaders.value == nil
            return await teamLeaders.load(observedAt: { await provider.observedAt("leaders-" + self.team.id) }, validityAt: { await provider.validityAt("leaders-" + self.team.id) }) {
                try await provider.homeLeaders(team: team.id, force: force) { [weak self] feed, date, validity in
                    guard needsProgress, let self else { return }
                    await self.teamLeaders.showProgress(.init(date: date, value: feed, validity: validity))
                }
            }
        case "conference-leaders":
            await leagueLeaders.restore()
            await conferenceLeaders.restore()
            async let league = leagueLeaders.load(observedAt: { await provider.observedAt("leaders") }, validityAt: { await provider.validityAt("leaders") }) { try await provider.leaders(team: nil, force: force) }
            async let conference = conferenceLeaders.load(observedAt: { await provider.observedAt("leaders") }, validityAt: { await provider.validityAt("leaders") }) {
                try await provider.conferenceLeaders(self.team.conference, force: force)
            }
            let results = await (league, conference)
            return results.0 && results.1
        default: return true
        }
    }
    private func loadBDL(_ job: String, provider: BDLProvider, force: Bool) async -> Bool {
        switch job {
        case "schedule":
            return await schedule.load(observedAt: { await provider.observedAt("schedule-" + self.team.id) }, validityAt: { await provider.validityAt("schedule-" + self.team.id) }, initialSnapshot: {
                guard let saved = try? await provider.cachedSchedule(team: self.team.id) else { return nil }
                return NBASection<NBASchedule>.Saved(date: saved.date, value: saved.value)
            }) {
                try await provider.schedule(team: team.id, force: force)
            }
        case "scoreboard", "games-day":
            let date = job == "scoreboard" ? Date() : gamesDate
            let section = job == "scoreboard" ? scoreboard : gamesDay
            let key = "games-" + String(Int(Calendar.current.startOfDay(for: date).timeIntervalSince1970))
            return await section.load(observedAt: { await provider.observedAt(key) }, validityAt: { await provider.validityAt(key) }) {
                try await provider.scoreboard(on: date, force: force)
            }
        case "standings":
            return await standings.load(observedAt: { await provider.observedAt("standings") }, validityAt: { await provider.validityAt("standings") }) {
                try await provider.standings(force: force)
            }
        case "leaders" where sharedStats == nil:
            await restoreSelectedBDLLeaders(provider: provider)
            return await teamLeaders.load(observedAt: { await provider.observedAt("leaders-" + self.team.id) }, validityAt: { await provider.validityAt("leaders-" + self.team.id) }) {
                try await provider.leaders(team: self.team.id, force: force)
            }
        case "conference-leaders" where sharedStats == nil:
            guard !bdlLeadersLoading else { return false }
            bdlLeadersLoading = true
            defer { bdlLeadersLoading = false }
            await restoreBDLLeaders(provider: provider)
            async let league = leagueLeaders.load(observedAt: { await provider.observedAt("leaders") }, validityAt: { await provider.validityAt("leaders") }) { try await provider.leaders(team: nil, force: force) }
            async let conference = conferenceLeaders.load(observedAt: { await provider.observedAt("leaders") }, validityAt: { await provider.validityAt("leaders") }) { await self.conferenceFeed(try await provider.leaders(team: nil, force: force)) }
            let results = await (league, conference)
            return results.0 && results.1
        case "leaders", "conference-leaders":
            // Restore every scope before any rate-limited network work. Home must
            // never wait for league pagination just to display its saved top five.
            guard !bdlLeadersLoading else { return false }
            bdlLeadersLoading = true
            defer { bdlLeadersLoading = false }
            await restoreBDLLeaders(provider: provider)
            async let league = leagueLeaders.load(observedAt: { await provider.observedAt("leaders") }, validityAt: { await provider.validityAt("leaders") }) {
                try await provider.leaders(team: nil, force: force)
            }
            async let selected = teamLeaders.load(observedAt: { await provider.observedAt("leaders") }, validityAt: { await provider.validityAt("leaders") }) {
                try await provider.leaders(team: self.team.id, force: force)
            }
            async let conference = conferenceLeaders.load(observedAt: { await provider.observedAt("leaders") }, validityAt: { await provider.validityAt("leaders") }) {
                await self.conferenceFeed(try await provider.leaders(team: nil, force: force))
            }
            let results = await (league, selected, conference)
            return results.0 && results.1 && results.2
        default: return true
        }
    }
    private func conferenceFeed(_ feed: NBALeaders) -> NBALeaders {
        let ids = Set(sport.teams.filter { $0.conference == team.conference }.map(\.id))
        return filteredLeaders(feed, teams: ids)
    }
    private func filteredLeaders(_ feed: NBALeaders, teams: Set<String>) -> NBALeaders {
        NBALeaders(season: feed.season, categories: feed.categories.map {
            NBALeaderCategory(id: $0.id, label: $0.label, abbreviation: $0.abbreviation,
                              leaders: $0.leaders.filter { teams.contains($0.teamID) })
        }, profilePlayers: feed.profilePlayers?.filter { teams.contains($0.teamID) })
    }
    func restoreBDLLeaders(provider: BDLProvider) async {
        if let task = leadersRestoreTask { await task.value; return }
        let task = Task {
            // A small selected-team snapshot can paint Home without waiting for the
            // complete league fallback or any paced provider work.
            await restoreSelectedBDLLeaders(provider: provider)
            await leagueLeaders.restore(initialSnapshot: {
                guard let saved = try? await provider.cachedLeaders() else { return nil }
                let snapshot = NBASection<NBALeaders>.Saved(date: saved.date, value: saved.value)
                if self.sharedStats == nil, let data = try? JSONEncoder().encode(snapshot) { await self.leagueLeadersSnapshotCache.write(data) }
                return snapshot
            })
            await conferenceLeaders.restore(initialSnapshot: {
                guard let feed = self.leagueLeaders.value, let date = self.leagueLeaders.updated else { return nil }
                return .init(date: date, value: self.conferenceFeed(feed))
            })
        }
        leadersRestoreTask = task
        await task.value
    }
    func restoreSelectedBDLLeaders(provider: BDLProvider) async {
        if let task = selectedLeadersRestoreTask { await task.value; return }
        let task = Task {
            await teamLeaders.restore(initialSnapshot: {
                let saved: (value: NBALeaders, date: Date)
                if let selected = try? await provider.cachedLeaders(team: self.team.id) { saved = selected }
                else {
                    await self.leagueLeaders.restore(initialSnapshot: {
                        guard let league = try? await provider.cachedLeaders() else { return nil }
                        let snapshot = NBASection<NBALeaders>.Saved(date: league.date, value: league.value)
                        if self.sharedStats == nil, let data = try? JSONEncoder().encode(snapshot) { await self.leagueLeadersSnapshotCache.write(data) }
                        return snapshot
                    })
                    guard let league = self.leagueLeaders.value, let date = self.leagueLeaders.updated else { return nil }
                    saved = (self.filteredLeaders(league, teams: [self.team.id]), date)
                }
                let snapshot = NBASection<NBALeaders>.Saved(date: saved.date, value: saved.value)
                if self.sharedStats == nil, let data = try? JSONEncoder().encode(snapshot) { await self.teamLeadersSnapshotCache.write(data) }
                return snapshot
            })
        }
        selectedLeadersRestoreTask = task
        await task.value
    }
    func selectGamesDate(_ date: Date) {
        let day = Calendar.current.startOfDay(for: date)
        guard day != gamesDate else { return }
        gamesDate = day
        // A separate section prevents an earlier request from overwriting a new date.
        gamesDay = NBASection(key: "\(cachePrefix)games-\(weeklyLeagueCalendar ? "week" : "day")-\(Int(day.timeIntervalSince1970))", requiresValidity: sharedStats != nil || provider.snapshotCacheNamespace != nil, expectedTeamID: sharedStats?.teamID)
    }
    private func leagueLeaderFeed(force: Bool) async throws -> NBALeaders {
        let feeds = try await withThrowingTaskGroup(of: NBALeaders.self, returning: [NBALeaders].self) { group in
            for member in sport.teams {
                group.addTask { [provider] in try await provider.leaders(team: member.id, force: force) }
            }
            var results: [NBALeaders] = []
            for try await feed in group { results.append(feed) }
            return results
        }
        guard let season = feeds.first?.season else { throw URLError(.cannotParseResponse) }
        try NBAParse.require(!season.isEmpty && feeds.allSatisfy { $0.season == season })
        let categories = sport.allLeaderCategories.map { key, short, label in
            var unique: [String: NBALeader] = [:]
            for feed in feeds {
                for player in feed.categories.first(where: { $0.id == key })?.leaders ?? [] {
                    if let old = unique["\(player.teamID):\(player.id)"], old.value >= player.value { continue }
                    unique["\(player.teamID):\(player.id)"] = player
                }
            }
            let players = unique.values.sorted { $0.value == $1.value ? $0.name < $1.name : $0.value > $1.value }
            return NBALeaderCategory(id: key, label: label, abbreviation: short, leaders: players)
        }
        return NBALeaders(season: season, categories: categories)
    }
    func box(_ id: String) -> NBASection<NBABoxScore> {
        if let box = boxes[id] { return box }
        if boxes.count >= 8 { boxes.removeValue(forKey: boxes.keys.sorted().first!) }
        let box = NBASection<NBABoxScore>(key: "\(cachePrefix)box-\(id)", requiresValidity: provider.snapshotCacheNamespace != nil)
        boxes[id] = box
        return box
    }
    func boxVisible(_ id: String, _ visible: Bool) {
        let box = box(id), provider = self.provider
        scheduler.register("box-\(id)", isLive: { box.value?.game.isLive == true }) {
            await box.load(observedAt: { await self.boxObservation(provider, id: id) }, validityAt: { await self.boxValidity(provider, id: id) }) { try await provider.box(game: id, force: false) }
        }
        scheduler.setVisible(visible, observer: "box-\(id)", jobs: ["box-\(id)"])
    }
    func loadHomeBox(_ id: String) async {
        let section = box(id)
        await section.restore()
        guard !Task.isCancelled else { return }
        if let cached = section.value, cached.game.isFinal {
            // Re-project older BDL snapshots when Home needs newly decoded stats.
            let needsNBAStats = sport == .nba && cached.teams.contains { team in
                team.players.contains { player in
                    player.id.hasPrefix("bdl-") && ["TO", "OREB", "DREB", "PF"].contains { player.stats[$0] == nil }
                }
            }
            let needsNFLStats = sport == .nfl && cached.teams.contains { team in
                !team.stats.isEmpty && !team.stats.contains { $0.id == "interceptions_thrown" }
            }
            if !needsNBAStats && !needsNFLStats { return }
        }
        await refreshBox(id, force: false)
    }
    func refreshBox(_ id: String, force: Bool = true) async {
        _ = await box(id).load(observedAt: { await self.boxObservation(self.provider, id: id) },
                               validityAt: { await self.boxValidity(self.provider, id: id) }) {
            try await provider.box(game: id, force: force)
        }
    }
}
