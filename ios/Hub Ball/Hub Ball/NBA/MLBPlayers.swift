import Foundation

nonisolated struct MLBPlayer: Codable, Identifiable, Sendable {
    let id: Int
    let name: String
    let position: String
    let jersey: String
    let facts: [String: String]
    init(_ row: NBAJSON) throws {
        guard let id = Int(row["id"].string), id > 0 else { throw BDLError.invalidResponse }
        let full = row["full_name"].string
        let name = full.isEmpty ? [row["first_name"].string, row["last_name"].string].filter { !$0.isEmpty }.joined(separator: " ") : full
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw BDLError.invalidResponse }
        self.id = id; self.name = name; position = row["position"].string; jersey = row["jersey"].string
        let fields = [("College", "college"), ("Age", "age"), ("Height", "height"), ("Weight", "weight"),
                      ("Birthplace", "birth_place"), ("Born", "dob"), ("Draft", "draft"), ("Bats / Throws", "bats_throws")]
        facts = Dictionary(uniqueKeysWithValues: fields.compactMap { title, key in
            let value = row[key].string.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : (title, value)
        })
    }
    var biography: [(String, String)] {
        ["College", "Age", "Height", "Weight", "Birthplace", "Born", "Draft", "Bats / Throws"].compactMap { key in facts[key].map { (key, $0) } }
    }
}

nonisolated enum MLBPlayerStat: String, CaseIterable, Identifiable, Sendable {
    case games = "batting_gp"
    case atBats = "batting_ab"
    case runs = "batting_r"
    case hits = "batting_h"
    case doubles = "batting_2b"
    case triples = "batting_3b"
    case homeRuns = "batting_hr"
    case rbi = "batting_rbi"
    case walks = "batting_bb"
    case strikeouts = "batting_so"
    case stolenBases = "batting_sb"
    case totalBases = "batting_tb"
    case average = "batting_avg"
    case obp = "batting_obp"
    case slugging = "batting_slg"
    case ops = "batting_ops"
    case batWAR = "batting_war"
    case pitchGames = "pitching_gp"
    case starts = "pitching_gs"
    case wins = "pitching_w"
    case losses = "pitching_l"
    case era = "pitching_era"
    case innings = "pitching_ip"
    case pitchHits = "pitching_h"
    case earnedRuns = "pitching_er"
    case pitchHomeRuns = "pitching_hr"
    case pitchWalks = "pitching_bb"
    case pitchStrikeouts = "pitching_k"
    case whip = "pitching_whip"
    case saves = "pitching_sv"
    case holds = "pitching_hld"
    case qualityStarts = "pitching_qs"
    case k9 = "pitching_k_per_9"
    case pitchWAR = "pitching_war"
    case fieldGames = "fielding_gp"
    case fieldStarts = "fielding_gs"
    case chances = "fielding_tc"
    case putouts = "fielding_po"
    case assists = "fielding_a"
    case errors = "fielding_e"
    case fieldPct = "fielding_fp"
    case doublePlays = "fielding_dp"
    case passedBalls = "fielding_pb"
    case caughtStealing = "fielding_cs"
    case stealAttempts = "fielding_sba"
    case defWAR = "fielding_dwar"
    var id: String { rawValue }
    var leaderColumn: LabLeaderColumn { .init(id: rawValue, short: title, label: label) }
    var title: String {
        switch self {
        case .games: "GP"
        case .atBats: "AB"
        case .runs: "R"
        case .hits: "H"
        case .doubles: "2B"
        case .triples: "3B"
        case .homeRuns: "HR"
        case .rbi: "RBI"
        case .walks: "BB"
        case .strikeouts: "SO"
        case .stolenBases: "SB"
        case .totalBases: "TB"
        case .average: "AVG"
        case .obp: "OBP"
        case .slugging: "SLG"
        case .ops: "OPS"
        case .batWAR: "WAR"
        case .pitchGames: "GP"
        case .starts: "GS"
        case .wins: "W"
        case .losses: "L"
        case .era: "ERA"
        case .innings: "IP"
        case .pitchHits: "H"
        case .earnedRuns: "ER"
        case .pitchHomeRuns: "HR"
        case .pitchWalks: "BB"
        case .pitchStrikeouts: "SO"
        case .whip: "WHIP"
        case .saves: "SV"
        case .holds: "HLD"
        case .qualityStarts: "QS"
        case .k9: "K/9"
        case .pitchWAR: "WAR"
        case .fieldGames: "GP"
        case .fieldStarts: "GS"
        case .chances: "TC"
        case .putouts: "PO"
        case .assists: "A"
        case .errors: "E"
        case .fieldPct: "FP%"
        case .doublePlays: "DP"
        case .passedBalls: "PB"
        case .caughtStealing: "CS"
        case .stealAttempts: "SBA"
        case .defWAR: "dWAR"
        }
    }
    var label: String {
        switch self {
        case .games: "Games played"
        case .atBats: "At bats"
        case .runs: "Runs"
        case .hits: "Hits"
        case .doubles: "Doubles"
        case .triples: "Triples"
        case .homeRuns: "Home runs"
        case .rbi: "Runs batted in"
        case .walks: "Walks"
        case .strikeouts: "Strikeouts"
        case .stolenBases: "Stolen bases"
        case .totalBases: "Total bases"
        case .average: "Batting average"
        case .obp: "On-base percentage"
        case .slugging: "Slugging percentage"
        case .ops: "On-base plus slugging"
        case .batWAR: "Batting wins above replacement"
        case .pitchGames: "Pitching games"
        case .starts: "Starts"
        case .wins: "Wins"
        case .losses: "Losses"
        case .era: "Earned run average"
        case .innings: "Innings pitched"
        case .pitchHits: "Hits allowed"
        case .earnedRuns: "Earned runs"
        case .pitchHomeRuns: "Home runs allowed"
        case .pitchWalks: "Walks allowed"
        case .pitchStrikeouts: "Pitching strikeouts"
        case .whip: "Walks and hits per inning"
        case .saves: "Saves"
        case .holds: "Holds"
        case .qualityStarts: "Quality starts"
        case .k9: "Strikeouts per nine innings"
        case .pitchWAR: "Pitching wins above replacement"
        case .fieldGames: "Fielding games"
        case .fieldStarts: "Fielding starts"
        case .chances: "Total chances"
        case .putouts: "Putouts"
        case .assists: "Assists"
        case .errors: "Errors"
        case .fieldPct: "Fielding percentage"
        case .doublePlays: "Double plays"
        case .passedBalls: "Passed balls"
        case .caughtStealing: "Caught stealing"
        case .stealAttempts: "Steal attempts"
        case .defWAR: "Defensive wins above replacement"
        }
    }
    var group: MLBPlayerGroup { rawValue.hasPrefix("batting_") ? .batting : rawValue.hasPrefix("pitching_") ? .pitching : .fielding }
    var isRate: Bool { [.average, .obp, .slugging, .ops, .era, .whip, .k9, .fieldPct].contains(self) }
    var decimals: Int {
        if [.average, .obp, .slugging, .ops, .fieldPct].contains(self) { return 3 }
        if [.era, .whip, .k9].contains(self) { return 2 }
        if [.innings, .batWAR, .pitchWAR, .defWAR].contains(self) { return 1 }
        return 0
    }
    func display(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        let text = value.formatted(.number.locale(Locale(identifier: "en_US")).precision(.fractionLength(decimals)))
        return [.average, .obp, .slugging, .ops, .fieldPct].contains(self) && text.hasPrefix("0.") ? String(text.dropFirst()) : text
    }
}

nonisolated enum MLBPlayerGroup: String, CaseIterable, Identifiable, Sendable {
    case batting = "Batting", pitching = "Pitching", fielding = "Fielding"
    var id: String { rawValue }
    var columns: [MLBPlayerStat] {
        switch self {
        case .batting: [.games, .atBats, .batWAR, .average, .ops, .homeRuns, .rbi, .triples, .doubles, .slugging, .obp, .totalBases, .stolenBases, .strikeouts, .walks, .hits, .runs]
        case .pitching: [.pitchGames, .starts, .wins, .losses, .era, .innings, .pitchHits, .earnedRuns, .pitchHomeRuns, .pitchWalks, .pitchStrikeouts, .whip, .saves, .holds, .qualityStarts, .k9, .pitchWAR]
        case .fielding: [.fieldGames, .fieldStarts, .chances, .putouts, .assists, .errors, .fieldPct, .doublePlays, .passedBalls, .caughtStealing, .stealAttempts, .defWAR]
        }
    }
    static func initial(position: String) -> Self { ["P", "SP", "RP", "Pitcher", "Starting Pitcher", "Relief Pitcher"].contains(position) ? .pitching : .batting }
}

nonisolated struct MLBSeasonLine: Codable, Sendable {
    private var values: [String: Double]
    init(_ row: NBAJSON) {
        values = Dictionary(uniqueKeysWithValues: MLBPlayerStat.allCases.compactMap { stat in
            row[stat.rawValue].number.flatMap { $0.isFinite ? (stat.rawValue, $0) : nil }
        })
        if let ip = values[MLBPlayerStat.innings.rawValue], Self.outs(ip) == nil { values.removeValue(forKey: MLBPlayerStat.innings.rawValue) }
    }
    func value(_ stat: MLBPlayerStat) -> Double? { values[stat.rawValue] }
    func display(_ stat: MLBPlayerStat) -> String { stat.display(value(stat)) }
    func has(_ group: MLBPlayerGroup) -> Bool { group.columns.dropFirst().contains { value($0) != nil } }
    // Baseball .1 and .2 mean outs, never decimal fractions of an inning.
    static func outs(_ innings: Double) -> Int? {
        guard innings.isFinite, innings >= 0, innings < 1_000_000 else { return nil }
        let whole = floor(innings), digit = (innings - whole) * 10
        let out = digit.rounded()
        guard abs(out - digit) < 0.0001, out >= 0, out <= 2 else { return nil }
        return Int(whole) * 3 + Int(out)
    }
    static func total(_ lines: [Self]) -> Self? {
        guard var result = lines.first else { return nil }
        result.values = [:]
        for group in MLBPlayerGroup.allCases {
            // A player can bat in a season without pitching. Only seasons with
            // reported data for this group contribute; partial fields stay unknown.
            let relevant = lines.filter { line in group.columns.contains { line.value($0) != nil } }
            guard !relevant.isEmpty else { continue }
            for stat in group.columns where !stat.isRate {
                let found = relevant.compactMap { $0.value(stat) }
                guard found.count == relevant.count else { continue }
                if stat == .innings {
                    let outs = found.compactMap(Self.outs)
                    if outs.count == found.count { let n = outs.reduce(0, +); result.values[stat.rawValue] = Double(n / 3) + Double(n % 3) / 10 }
                } else { result.values[stat.rawValue] = found.reduce(0, +) }
            }
        }
        func ratio(_ stat: MLBPlayerStat, _ numerator: Double?, _ denominator: Double?, scale: Double = 1) {
            if let n = numerator, let d = denominator, d > 0 { result.values[stat.rawValue] = n / d * scale }
        }
        ratio(.average, result.value(.hits), result.value(.atBats))
        ratio(.slugging, result.value(.totalBases), result.value(.atBats))
        let innings = result.value(.innings).flatMap(Self.outs).map { Double($0) / 3 }
        ratio(.era, result.value(.earnedRuns), innings, scale: 9)
        ratio(.k9, result.value(.pitchStrikeouts), innings, scale: 9)
        if let h = result.value(.pitchHits), let bb = result.value(.pitchWalks) { ratio(.whip, h + bb, innings) }
        if let po = result.value(.putouts), let a = result.value(.assists) { ratio(.fieldPct, po + a, result.value(.chances)) }
        // Season totals omit HBP and sacrifice flies. Never average rounded OBP
        // or invent a career OBP/OPS without their exact denominators.
        return result
    }
}

nonisolated enum MLBPlayerTable {
    static func ordered<T>(_ rows: [T], sort: String, ascending: Bool,
                           name: (T) -> String, id: (T) -> Int, line: (T) -> MLBSeasonLine?) -> [T] {
        rows.sorted { lhs, rhs in
            if let stat = MLBPlayerStat(rawValue: sort) {
                let left = line(lhs)?.value(stat), right = line(rhs)?.value(stat)
                if let left, let right, left != right { return ascending ? left < right : left > right }
                if (left == nil) != (right == nil) { return left != nil }
            }
            let names = name(lhs).localizedStandardCompare(name(rhs))
            if names != .orderedSame { return (sort == "name" || sort == "season") && !ascending ? names == .orderedDescending : names == .orderedAscending }
            return id(lhs) < id(rhs)
        }
    }
}

nonisolated struct MLBCareerSnapshot: Codable, Sendable {
    var seasons: [Int: MLBSeasonLine]
    var checkedSeasons: Set<Int>
    var updated: Date
    var latestCheckedSeason: Int
    var validity: LabStatsValidity? = nil
    var complete: Bool { latestCheckedSeason >= 2002 && Set(2002...latestCheckedSeason).isSubset(of: checkedSeasons) }
    var total: MLBSeasonLine? { complete ? MLBSeasonLine.total(Array(seasons.values)) : nil }
}

actor MLBPlayers {
    static let forLab = MLBPlayers(client: .forMLB)
    let client: BDLClient
    let directory: URL?
    let year: Int
    init(client: BDLClient = .shared, directory: URL? = nil, season: Int = BDLMLBParse.season()) {
        self.client = client; self.directory = directory; year = season
    }
    func player(_ id: Int, force: Bool = false) async throws -> MLBPlayer {
        guard id > 0 else { throw BDLError.invalidResponse }
        let response = try await client.request("/mlb/v1/players/\(id)", ttl: 86400, force: force, cancelWithCaller: true)
        let row = try response.json["data"]
        try Task.checkCancellation()
        let player = try MLBPlayer(row)
        guard player.id == id else { throw BDLError.invalidResponse }
        return player
    }

    static func rosterRoute(_ team: String) throws -> String {
        "/mlb/v1/players/active?team_ids[]=\(try BDLMLBParse.providerID(team))&per_page=100"
    }
    func statsRoute(team: String? = nil, player: Int? = nil, season: Int, phase: BDLCareerPhase = .regular) throws -> String {
        var route = "/mlb/v1/season_stats?season=\(season)&season_type=\(phase == .regular ? "regular" : "postseason")&per_page=100"
        if let team { route += "&team_id=\(try BDLMLBParse.providerID(team))" }
        if let player { guard player > 0 else { throw BDLError.invalidResponse }; route += "&player_ids[]=\(player)" }
        return route
    }
    private func parseRoster(_ rows: [NBAJSON], team: String) throws -> [MLBPlayer] {
        let expected = try BDLMLBParse.providerID(team)
        var players: [Int: MLBPlayer] = [:]
        for row in rows {
            guard Int(row["team"]["id"].string) == expected else { throw BDLError.invalidResponse }
            let player = try MLBPlayer(row)
            players[player.id] = player
        }
        return players.values.sorted { $0.name == $1.name ? $0.id < $1.id : $0.name < $1.name }
    }
    private func parseStats(_ rows: [NBAJSON], season: Int, phase: BDLCareerPhase, player: Int? = nil, team: String? = nil) throws -> [Int: MLBSeasonLine] {
        var result: [Int: MLBSeasonLine] = [:]
        for row in rows {
            if let team, try BDLMLBParse.seasonTeam(row).id != team { continue }
            guard let id = Int(row["player"]["id"].string), id > 0, player == nil || id == player,
                  Int(row["season"].string) == season, row["postseason"].exists,
                  row["postseason"].bool == (phase == .playoffs), result[id] == nil else { throw BDLError.invalidResponse }
            guard row["season_type"].string.isEmpty || row["season_type"].string == (phase == .regular ? "regular" : "postseason") else { throw BDLError.invalidResponse }
            result[id] = MLBSeasonLine(row)
        }
        return result
    }
    func cachedRoster(team: String) async throws -> (players: [MLBPlayer], date: Date, validity: LabStatsValidity?)? {
        guard let response = try await client.cachedPages(Self.rosterRoute(team), maxAge: 7 * 86400) else { return nil }
        return (try parseRoster(response.rows, team: team), response.date, response.validity)
    }
    func roster(team: String, force: Bool) async throws -> (players: [MLBPlayer], date: Date, validity: LabStatsValidity?) {
        let response = try await client.pages(Self.rosterRoute(team), ttl: 86400, force: force, cancelWithCaller: true)
        return (try parseRoster(response.rows, team: team), response.date, response.validity)
    }
    func cachedStats(team: String) async throws -> (stats: [Int: MLBSeasonLine], date: Date, validity: LabStatsValidity?)? {
        guard let response = try await client.cachedPages(statsRoute(team: HubStatsTransport.currentScreen == nil ? nil : team, season: year), maxAge: 7 * 86400) else { return nil }
        return (try parseStats(response.rows, season: year, phase: .regular, team: team), response.date, response.validity)
    }
    func stats(team: String, force: Bool) async throws -> (stats: [Int: MLBSeasonLine], date: Date, validity: LabStatsValidity?) {
        let response = try await client.pages(statsRoute(team: HubStatsTransport.currentScreen == nil ? nil : team, season: year), ttl: 3600, force: force, cancelWithCaller: true)
        return (try parseStats(response.rows, season: year, phase: .regular, team: team), response.date, response.validity)
    }
    private func cache(_ id: Int, _ phase: BDLCareerPhase, progress: Bool = false) -> NBAFileCache {
        NBAFileCache(name: client.cacheName("nba-mlb-bdl-career\(progress ? "-progress" : "")-v1-\(id)-\(phase.rawValue).json"), directory: directory)
    }
    func saved(_ id: Int, phase: BDLCareerPhase) async -> MLBCareerSnapshot? {
        guard let data = await cache(id, phase).read(), let saved = try? JSONDecoder().decode(MLBCareerSnapshot.self, from: data),
              saved.complete, client.sharedCacheNamespace == nil || saved.validity?.isUsable(at: .now) == true, saved.latestCheckedSeason <= year,
              (client.sharedCacheNamespace != nil || (0..<(30 * 86400)).contains(Date().timeIntervalSince(saved.updated))) else { return nil }
        return saved
    }
    func career(_ id: Int, phase: BDLCareerPhase, force: Bool,
                progress: @Sendable (MLBCareerSnapshot) async -> Void) async throws -> MLBCareerSnapshot {
        if client.sharedCacheNamespace != nil {
            let response = try await client.sharedCareer(player: id, sport: .mlb, phase: phase, force: force)
            let raw = try response.json["data"].array[0], years = raw["checkedYears"].array.compactMap { Int($0.string) }
            guard Set(years) == Set(2002...year), years.count == year - 2001, raw["latestCheckedSeason"].number == Double(year),
                  raw["seasons"].array.count == years.count, let validity = response.validity else { throw LabStatsError.unavailable }
            var result = MLBCareerSnapshot(seasons: [:], checkedSeasons: Set(years), updated: response.date, latestCheckedSeason: year, validity: validity)
            var seen = Set<Int>()
            for season in raw["seasons"].array {
                guard let y = Int(season["year"].string), Set(years).contains(y), seen.insert(y).inserted else { throw LabStatsError.unavailable }
                let values = try parseStats(season["rows"].array, season: y, phase: phase, player: id)
                result.seasons[y] = values[id]
            }
            await cache(id, phase).write(try JSONEncoder().encode(result))
            return result
        }
        guard id > 0, year >= 2002 else { throw BDLError.invalidResponse }
        let baseline = await saved(id, phase: phase)
        var result = MLBCareerSnapshot(seasons: [:], checkedSeasons: [], updated: .now, latestCheckedSeason: year)
        if !force, let baseline {
            result.seasons = baseline.seasons.filter { $0.key < baseline.latestCheckedSeason }
            result.checkedSeasons = baseline.checkedSeasons.filter { $0 < baseline.latestCheckedSeason }
        }
        if !force, let data = await cache(id, phase, progress: true).read(),
           let pending = try? JSONDecoder().decode(MLBCareerSnapshot.self, from: data), pending.latestCheckedSeason == year,
           pending.updated >= (baseline?.updated ?? .distantPast),
           (0..<(7 * 86400)).contains(Date().timeIntervalSince(pending.updated)) { result = pending }
        await progress(result)
        for season in stride(from: year, through: 2002, by: -1) where !result.checkedSeasons.contains(season) {
            try Task.checkCancellation()
            let response = try await client.pages(statsRoute(player: id, season: season, phase: phase), ttl: 86400,
                                                  force: force, cancelWithCaller: true)
            let stats = try parseStats(response.rows, season: season, phase: phase, player: id)
            try Task.checkCancellation()
            result.seasons[season] = stats[id]
            result.checkedSeasons.insert(season)
            result.updated = min(result.updated, response.date)
            await cache(id, phase, progress: true).write(try JSONEncoder().encode(result))
            await progress(result)
        }
        try Task.checkCancellation()
        await cache(id, phase).write(try JSONEncoder().encode(result))
        await cache(id, phase, progress: true).remove()
        return result
    }
}
