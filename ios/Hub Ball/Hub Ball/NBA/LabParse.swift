import Foundation

nonisolated enum LabParse {
    /// Read exact season totals from player statistics, including NHL shots/PP goals.
    /// NFL defensive sacks/interceptions must never come from the passing group.
    static func teamLeaders(_ json: NBAJSON, team: String, sport: LabSport) throws -> NBALeaders {
        try NBAParse.require(json["team"]["id"].string == team && json["results"].exists)
        let categories = sport.allLeaderCategories.map { key, short, label in
            let group: String
            if sport == .nba { group = "game" }
            else if sport == .mlb { group = "batting" }
            else if sport == .nhl { group = ["savePct", "avgGoalsAgainst", "saves", "goalsAgainst", "shotsAgainst"].contains(key) ? "goalkeeping" : "team" }
            else {
                switch key {
                case "receivingYards", "receivingTouchdowns", "receptions": group = "receiving"
                case "rushingYards", "rushingTouchdowns": group = "rushing"
                case "passingYards", "passingTouchdowns": group = "passing"
                default: group = "defensive"
                }
            }
            let players = json["results"].array.first { $0["name"].string == group }?["leaders"].array ?? []
            var seen = Set<String>()
            let leaders: [NBALeader] = players.compactMap { player in
                let athlete = player["athlete"]
                let stats = player["statistics"].array.flatMap { $0["stats"].array }
                let statKey: String
                switch key {
                case "threePointersPerGame": statKey = "avgThreePointFieldGoalsMade"
                case "pointsPerGame": statKey = "avgPoints"
                case "assistsPerGame": statKey = "avgAssists"
                case "reboundsPerGame": statKey = "avgRebounds"
                case "blocksPerGame": statKey = "avgBlocks"
                case "stealsPerGame": statKey = "avgSteals"
                default: statKey = key
                }
                guard let stat = stats.first(where: { $0["name"].string == statKey }), let value = stat["value"].number,
                      value.isFinite, !athlete["id"].string.isEmpty, !athlete["displayName"].string.isEmpty,
                      seen.insert(athlete["id"].string).inserted else { return nil }
                return NBALeader(id: athlete["id"].string, name: athlete["displayName"].string, teamID: team,
                                 display: stat["displayValue"].string, value: value)
            }.sorted { $0.value == $1.value ? $0.name < $1.name : $0.value > $1.value }
            return NBALeaderCategory(id: key, label: label, abbreviation: short, leaders: leaders)
        }
        let season = json["requestedSeason"]["displayName"].string
        return NBALeaders(season: season.isEmpty ? json["season"]["displayName"].string : season, categories: categories)
    }
}
