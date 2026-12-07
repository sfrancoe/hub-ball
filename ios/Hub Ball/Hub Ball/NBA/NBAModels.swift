import Foundation

nonisolated struct LabXSource: Codable, Hashable, Sendable {
    let listID: String?
    enum CodingKeys: String, CodingKey { case listID = "list_id" }
    var listURL: URL? {
        guard let listID, !listID.isEmpty, listID.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return URL(string: "https://x.com/i/lists/\(listID)")
    }
}

nonisolated struct NBATeam: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    let city: String
    let abbreviation: String
    let color: String
    let conference: String
    var displayName: String? = nil
    var hubTeamID: String? = nil
    var alternateColor: String? = nil
    var sportID: String? = nil
    var bdlID: Int? = nil
    var division: String? = nil
    var sport: LabSport { LabSport(rawValue: sportID ?? "NBA") ?? .nba }
    var newsSources: [NBANewspaperSource]? = nil
    var x: LabXSource? = nil
    var socialSourceURL: URL? {
        guard sport == .mlb else { return x?.listURL }
        guard let id = hubTeamID, let hub = HubTeam(rawValue: id) else { return nil }
        return id == "boston" ? URL(string: "https://x.com/i/lists/1431748439818346496") : URL(string: "https://x.com/\(hub.xHandle)")
    }
    var curatedXFeedTitle: String { "Curated \(name) feed on X" }
    var hasSocialSource: Bool { sport == .nba || (sport == .mlb && hubTeamID != nil) || x?.listURL != nil }
    var fullName: String { displayName ?? "\(city) \(name)" }
    var logoAssetName: String { "LabTeam-\(sport.key)-\(id)" }
    var markColor: String {
        guard sport != .nba else { return color }
        func brightness(_ hex: String) -> Double {
            let value = Int(hex.replacingOccurrences(of: "#", with: ""), radix: 16) ?? 0
            return (0.2126 * Double((value >> 16) & 255) + 0.7152 * Double((value >> 8) & 255) + 0.0722 * Double(value & 255)) / 255
        }
        if brightness(color) > 0.35 { return color }
        if let alternateColor, brightness(alternateColor) > 0.35 { return alternateColor }
        return "#F5F1E8"
    }
    var placeName: String {
        guard sport.teams.filter({ $0.city == city }).count > 1 else { return city }
        let place = city == "New York" ? "NY" : ["LA", "Los Angeles"].contains(city) ? "LA" : city
        return "\(place) \(name)"
    }
    static let all: [NBATeam] = {
        guard let url = Bundle.main.url(forResource: "nba-teams", withExtension: "json"),
              let data = try? Data(contentsOf: url), let teams = try? JSONDecoder().decode([NBATeam].self, from: data) else { return [] }
        return teams
    }()
    static var boston: NBATeam { all.first { $0.id == "2" } ?? NBATeam(id: "2", name: "Celtics", city: "Boston", abbreviation: "BOS", color: "#008348", conference: "East") }
    static func find(_ id: String) -> NBATeam? { all.first { $0.id == id } }
}

nonisolated struct NBASide: Codable, Sendable {
    let teamID: String
    let abbreviation: String
    let name: String
    let score: Int?
    let quarters: [Int]
    var hits: Int? = nil
    var errors: Int? = nil
}
nonisolated struct NBAGame: Codable, Identifiable, Sendable {
    let id: String
    let date: Date
    let home: NBASide
    let away: NBASide
    let state: String
    let status: String
    let completed: Bool
    let venue: String
    let broadcast: String
    var nflWeek: Int? = nil
    var nflSeasonType: Int? = nil
    var isLive: Bool { state == "in" }
    var isFinal: Bool { completed && state == "post" && home.score != nil && away.score != nil }
    var isOffSchedule: Bool {
        let inactive = ["postponed", "canceled", "cancelled", "abandoned", "suspended"]
        return inactive.contains(state.lowercased()) || inactive.contains(status.lowercased())
    }
    func awaitsScore(at now: Date) -> Bool {
        // Allow for delayed starts and the gap between the start time and the first live report.
        !completed && !isLive && !isOffSchedule && (0..<6 * 3600).contains(now.timeIntervalSince(date))
    }
    func scheduleBroadcast(for sport: LabSport) -> String {
        guard sport == .nfl, broadcast.isEmpty else { return broadcast }
        return completed || isLive ? "TV unavailable" : "TV TBD"
    }
    func side(_ team: String) -> NBASide { home.teamID == team ? home : away }
    func opponent(_ team: String) -> NBASide { home.teamID == team ? away : home }
    func won(_ team: String) -> Bool? {
        guard isFinal, let own = side(team).score, let other = opponent(team).score else { return nil }
        return own == other ? nil : own > other
    }
}
nonisolated struct NBAStanding: Codable, Identifiable, Sendable {
    let id: String
    let conference: String
    let rank: Int
    let wins: Int
    let losses: Int
    let pct: String
    let gamesBehind: String
    let streak: String
    let lastTen: String
    let pointsFor: Double
    let pointsAgainst: Double
    var ties: String? = nil
    var overtimeLosses: String? = nil
    var points: String? = nil
    var differential: Double { pointsFor - pointsAgainst }
    var displayedGamesBehind: String {
        guard let value = Double(gamesBehind), value.isFinite else { return gamesBehind }
        return String(format: "%.1f", value)
    }
    var nbaConferenceDividerTitle: String? {
        switch rank {
        case 7: "PLAY-IN POSITIONS"
        case 11: "OUTSIDE THE TOP 10"
        default: nil
        }
    }

    func gamesBehindDivisionLeader(_ leader: Self) -> String {
        let gap = Double(leader.wins - wins + losses - leader.losses) / 2
        return gap == 0 ? "—" : String(format: "%.1f", gap)
    }
}

nonisolated struct LabStandingsDivision: Identifiable, Sendable {
    let name: String
    let rows: [NBAStanding]
    var id: String { name }

    static func leaderIDs(_ standings: [NBAStanding], sport: LabSport) -> Set<String> {
        Set(sport.conferences.flatMap { conference in
            groups(standings, sport: sport, conference: conference).compactMap { group in
                // Conference seeds preserve the provider's division tiebreak order.
                guard let first = group.rows.first, first.rank > 0 else { return nil as String? }
                return first.id
            }
        })
    }

    static func groups(_ standings: [NBAStanding], sport: LabSport, conference: String) -> [Self] {
        sport.divisions(conference: conference).map { division in
            Self(name: sport == .nfl ? "\(conference) \(division)" : division, rows: standings.filter {
                $0.conference == conference && sport.team($0.id)?.division == division
            }.sorted { $0.rank < $1.rank })
        }
    }
}
nonisolated struct NBAStat: Codable, Identifiable, Sendable {
    let id: String
    let label: String
    let display: String
    let value: Double?
}
nonisolated struct NBAPlayerLine: Codable, Identifiable, Sendable {
    let id: String
    let name: String
    let position: String
    let starter: Bool
    let didNotPlay: Bool
    let stats: [String: String]
    var participationKnown: Bool? = nil
}
nonisolated struct NBABoxTeam: Codable, Identifiable, Sendable {
    let id: String
    let stats: [NBAStat]
    let players: [NBAPlayerLine]
}
nonisolated struct NBABoxScore: Codable, Sendable {
    let game: NBAGame
    let teams: [NBABoxTeam]
}
nonisolated struct NBALeader: Codable, Identifiable, Sendable {
    let id: String
    let name: String
    let teamID: String
    let display: String
    let value: Double
}
nonisolated struct NBALeaderCategory: Codable, Identifiable, Sendable {
    let id: String
    let label: String
    let abbreviation: String
    let leaders: [NBALeader]
}
nonisolated struct NBANewsItem: Codable, Identifiable, Sendable {
    let id: String
    let headline: String
    let source: String
    let date: Date
    let url: URL
    var summary: String? = nil
    // Older saved articles came from feeds that required a timestamp.
    var publicationDateOnly: Bool? = nil

    var publicationLabel: String {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        if publicationDateOnly == true {
            style.timeZone = .gmt
        } else {
            style = style.hour().minute()
        }
        return date.formatted(style)
    }
}
nonisolated struct NBASchedule: Codable, Sendable {
    let season: String
    let games: [NBAGame]
}
nonisolated struct NBAProfileIdentity: Codable, Sendable {
    let id: String
    let name: String
    let teamID: String
}

nonisolated struct NBALeaders: Codable, Sendable {
    let season: String
    let categories: [NBALeaderCategory]
    var profilePlayers: [NBAProfileIdentity]? = nil
}

/// Bounded, typed JSON boundary: upstream shape changes never leak into views.
nonisolated enum NBAJSON: Decodable, Sendable {
    case object([String: NBAJSON]), array([NBAJSON]), string(String), number(Double), bool(Bool), null
    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([String: NBAJSON].self) { self = .object(v) }
        else { self = .array(try c.decode([NBAJSON].self)) }
    }
    subscript(_ key: String) -> NBAJSON { if case .object(let v) = self { return v[key] ?? .null }; return .null }
    var array: [NBAJSON] { if case .array(let v) = self { return v }; return [] }
    var string: String {
        switch self { case .string(let v): v; case .number(let v): Int(exactly: v).map(String.init) ?? String(v); default: "" }
    }
    var number: Double? { if case .number(let v) = self { return v }; return Double(string) }
    var bool: Bool { if case .bool(let v) = self { return v }; return false }
    var exists: Bool { if case .null = self { return false }; return true }
}

nonisolated enum NBAParse {
    static func date(_ value: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: value) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: value) ?? f.date(from: value.replacingOccurrences(of: "Z", with: ":00Z"))
    }
    static func json(_ data: Data) throws -> NBAJSON { try JSONDecoder().decode(NBAJSON.self, from: data) }
    static func require(_ condition: Bool) throws { if !condition { throw URLError(.cannotParseResponse) } }
    static func game(_ e: NBAJSON) -> NBAGame? {
        guard !e["id"].string.isEmpty, let c = e["competitions"].array.first, let date = date(e["date"].string.isEmpty ? c["date"].string : e["date"].string),
              let home = c["competitors"].array.first(where: { $0["homeAway"].string == "home" }),
              let away = c["competitors"].array.first(where: { $0["homeAway"].string == "away" }) else { return nil }
        func side(_ s: NBAJSON) -> NBASide {
            let score = s["score"]["value"].number ?? s["score"].number
            return NBASide(teamID: s["team"]["id"].string, abbreviation: s["team"]["abbreviation"].string,
                           name: s["team"]["displayName"].string, score: score.map(Int.init),
                           quarters: s["linescores"].array.compactMap { ($0["value"].number ?? $0["displayValue"].number).map(Int.init) })
        }
        let status = c["status"].exists ? c["status"] : e["status"]
        let broadcast = c["broadcasts"].array.flatMap { b -> [String] in
            if !b["media"]["shortName"].string.isEmpty { return [b["media"]["shortName"].string] }
            return b["names"].array.map(\.string)
        }.joined(separator: " · ")
        return NBAGame(id: e["id"].string, date: date, home: side(home), away: side(away),
                       state: status["type"]["state"].string, status: status["type"]["shortDetail"].string,
                       completed: status["type"]["completed"].bool, venue: c["venue"]["fullName"].string, broadcast: broadcast)
    }
    static func schedule(_ d: NBAJSON) throws -> NBASchedule {
        try require(d["events"].exists && d["season"].exists)
        let games = d["events"].array.compactMap(game).sorted { $0.date < $1.date }
        try require(d["events"].array.isEmpty || !games.isEmpty)
        return NBASchedule(season: d["season"]["displayName"].string, games: games)
    }
    static func standings(_ d: NBAJSON, sport: LabSport = .nba) throws -> [NBAStanding] {
        try require(!d["children"].array.isEmpty)
        let rows = d["children"].array.flatMap { conference in
            conference["standings"]["entries"].array.map { entry in
                let stats = entry["stats"].array
                func s(_ name: String) -> NBAJSON { stats.first { $0["name"].string == name } ?? .null }
                return NBAStanding(id: entry["team"]["id"].string, conference: conference["abbreviation"].string,
                    rank: Int(s("playoffSeed")["value"].number ?? 99), wins: Int(s("wins")["value"].number ?? 0),
                    losses: Int(s("losses")["value"].number ?? 0), pct: s("winPercent")["displayValue"].string,
                    gamesBehind: s("gamesBehind")["displayValue"].string, streak: s("streak")["displayValue"].string,
                    lastTen: s("Last Ten Games")["displayValue"].string,
                    pointsFor: s("avgPointsFor")["value"].number ?? 0, pointsAgainst: s("avgPointsAgainst")["value"].number ?? 0,
                    ties: s("ties")["displayValue"].string, overtimeLosses: s("otLosses")["displayValue"].string, points: s("points")["displayValue"].string)
            }
        }
        try require(rows.count == sport.teamCount && Set(rows.map(\.id)).count == sport.teamCount)
        return rows.sorted { $0.rank < $1.rank }
    }
    static func stats(_ d: NBAJSON) throws -> [NBAStat] {
        let categories = d["results"]["stats"]["categories"].array
        try require(!categories.isEmpty)
        return categories.flatMap { $0["stats"].array.map(stat) }
    }
    static func stat(_ s: NBAJSON) -> NBAStat {
        NBAStat(id: s["name"].string, label: s["displayName"].string.isEmpty ? s["label"].string : s["displayName"].string,
                display: s["displayValue"].string, value: s["value"].number ?? Double(s["displayValue"].string))
    }
    static func leaders(_ d: NBAJSON) throws -> NBALeaders {
        try require(d["leaders"]["categories"].exists)
        return NBALeaders(season: d["requestedSeason"]["displayName"].string.isEmpty ? d["currentSeason"]["displayName"].string : d["requestedSeason"]["displayName"].string,
            categories: d["leaders"]["categories"].array.map { c in
                NBALeaderCategory(id: c["name"].string, label: c["displayName"].string, abbreviation: c["abbreviation"].string,
                    leaders: c["leaders"].array.compactMap { p in
                        guard let value = p["value"].number, !p["athlete"]["id"].string.isEmpty else { return nil }
                        return NBALeader(id: p["athlete"]["id"].string, name: p["athlete"]["displayName"].string,
                            teamID: p["team"]["id"].string, display: p["displayValue"].string, value: value)
                    })
            })
    }
    static func seasonThreePointers(_ d: NBAJSON, team: String) throws -> NBALeaders {
        try require(d["team"]["id"].string == team)
        guard let game = d["results"].array.first(where: { $0["name"].string == "game" }) else {
            throw URLError(.cannotParseResponse)
        }
        try require(game["leaders"].exists)
        let players: [NBALeader] = try game["leaders"].array.map { player -> NBALeader in
            let athlete = player["athlete"]
            let stats = player["statistics"].array.flatMap { $0["stats"].array }
            // Use the exact season count, never an average multiplied by games played.
            guard let count = stats.first(where: { $0["name"].string == "threePointFieldGoalsMade" })?["value"].number,
                  count.isFinite, count >= 0, count < Double(Int.max), count == count.rounded(),
                  !athlete["id"].string.isEmpty, !athlete["displayName"].string.isEmpty else {
                throw URLError(.cannotParseResponse)
            }
            return NBALeader(id: athlete["id"].string, name: athlete["displayName"].string,
                             teamID: team, display: String(Int(count)), value: count)
        }
        let rows = players.sorted { $0.value == $1.value ? $0.name < $1.name : $0.value > $1.value }
        try require(Set(rows.map(\.id)).count == rows.count)
        let season = d["requestedSeason"]["displayName"].string
        return NBALeaders(season: season.isEmpty ? d["season"]["displayName"].string : season,
                          categories: [NBALeaderCategory(id: "threePointFieldGoalsMade", label: "Season 3-point field goals made",
                                                         abbreviation: "3PM", leaders: rows)])
    }
    static func box(_ d: NBAJSON) throws -> NBABoxScore {
        guard let game = game(d["header"]) else { throw URLError(.cannotParseResponse) }
        let teams = d["boxscore"]["teams"].array.map { t in
            let id = t["team"]["id"].string
            let groups = d["boxscore"]["players"].array.first { $0["team"]["id"].string == id }?["statistics"].array ?? []
            let players = groups.flatMap { group in
                group["athletes"].array.map { p in
                    NBAPlayerLine(id: p["athlete"]["id"].string, name: p["athlete"]["displayName"].string,
                        position: p["athlete"]["position"]["abbreviation"].string, starter: p["starter"].bool,
                        didNotPlay: p["didNotPlay"].bool,
                        stats: Dictionary(zip(group["labels"].array.map(\.string), p["stats"].array.map(\.string)), uniquingKeysWith: { first, _ in first }))
                }
            }
            return NBABoxTeam(id: id, stats: t["statistics"].array.map(stat), players: players)
        }
        try require(teams.count == 2)
        return NBABoxScore(game: game, teams: teams)
    }
    static func news(_ d: NBAJSON, team: String) throws -> [NBANewsItem] {
        try require(d["articles"].exists)
        var seen = Set<String>()
        return d["articles"].array.compactMap { a in
            // The endpoint sometimes returns league-wide video or unrelated stories.
            let tagged = a["categories"].array.contains { $0["teamId"].string == team }
            guard tagged, a["type"].string != "Media", let published = LabNewsContent.publication(a["published"].string),
                  let url = URL(string: a["links"]["web"]["href"].string), url.scheme == "https",
                  !a["headline"].string.isEmpty, seen.insert(a["id"].string).inserted else { return nil }
            return NBANewsItem(id: a["id"].string, headline: a["headline"].string,
                              source: a["source"].string.isEmpty ? "ESPN" : a["source"].string, date: published.date, url: url,
                              summary: [a["description"], a["summary"]].map { LabNewsContent.text($0.string) }.first { !$0.isEmpty },
                              publicationDateOnly: published.dayOnly)
        }.sorted { $0.date > $1.date }
    }
}

nonisolated enum LabGameFilter: String, CaseIterable {
    case upcoming = "Upcoming", results = "Results"
    func select(_ games: [NBAGame], now: Date = .now) -> [NBAGame] {
        let ordered = games.sorted { $0.date < $1.date }
        let results = ordered.filter(\.isFinal)
        let live = ordered.filter(\.isLive)
        let upcoming = ordered.filter { !$0.completed && !$0.isLive && $0.date >= now }
        switch self {
        case .results: return Array(results.reversed())
        case .upcoming: return live + upcoming
        }
    }
}

nonisolated struct LabGameDay: Identifiable {
    let date: Date
    var games: [NBAGame]
    var id: Date { date }
    static func group(_ games: [NBAGame], calendar: Calendar = .current) -> [Self] {
        var groups: [Self] = []
        for game in games {
            let date = calendar.startOfDay(for: game.date)
            if let index = groups.firstIndex(where: { $0.date == date }) { groups[index].games.append(game) }
            else { groups.append(Self(date: date, games: [game])) }
        }
        return groups
    }
}
