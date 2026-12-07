import SwiftUI

struct LabLastGameTable {
    private static let playerLimit = 5

    let title: String
    let columns: [String]
    var rows: [Row]
    var isTeamComparison = false
    var spreadsStats = false
    var centersStats = false
    var fullColumnLabels: [String]? = nil

    func statLabel(_ index: Int) -> String {
        fullColumnLabels?[index] ?? columns[index]
    }

    struct Row {
        let name: String
        let values: [String]
        var athleteID: String? = nil
    }

    static func summary(game: NBAGame, box: NBABoxScore?, team: NBATeam) -> [Self] {
        guard game.isFinal else { return [] }
        let finalBox = box.flatMap { $0.game.id == game.id && $0.game.isFinal ? $0 : nil }
        let boxTeams = finalBox?.teams ?? []
        let players = boxTeams.first { $0.id == team.id }?.players ?? []
        var tables = playerTables(players, sport: team.sport)
        let result = finalBox?.game ?? game
        let sides = [result.side(team.id), result.opponent(team.id)]
        let teams = sides.map { side in boxTeams.first { $0.id == side.teamID } }
        if let comparison = teamTable(sides, teams: teams, sport: team.sport) { tables.append(comparison) }
        return tables
    }

    private static func playerTables(_ players: [NBAPlayerLine], sport: LabSport) -> [Self] {
        var selected = Set<String>()
        var tables: [Self] = []
        func add(_ title: String, columns: [String], keys: [String], rank: [String], count: Int) {
            let remaining = min(count, playerLimit - selected.count)
            guard remaining > 0 else { return }
            let playersWithStats = players.compactMap { player -> (NBAPlayerLine, [Double])? in
                guard !player.didNotPlay, !selected.contains(player.id) else { return nil }
                let values = rank.map { LabBoxSort.value(player.stats[$0], key: $0)?.first ?? 0 }
                return values.contains { $0 > 0 } ? (player, values) : nil
            }.sorted { lhs, rhs in
                lhs.1 == rhs.1 ? lhs.0.name < rhs.0.name : rhs.1.lexicographicallyPrecedes(lhs.1)
            }
            var rows: [Row] = []
            for (player, _) in playersWithStats.prefix(remaining) {
                selected.insert(player.id)
                let values = keys.map { sport == .nba ? nbaPlayerValue($0, player: player) : player.stats[$0] ?? "—" }
                rows.append(Row(name: player.name, values: values, athleteID: player.id))
            }
            guard !rows.isEmpty else { return }
            if let index = tables.firstIndex(where: { $0.title == title }) { tables[index].rows += rows }
            else { tables.append(Self(title: title, columns: columns, rows: rows, spreadsStats: sport == .nba)) }
        }

        switch sport {
        case .nba:
            let keys = ["MIN", "PTS", "FG%", "REB", "AST", "3PM", "3P%", "TO", "STL", "BLK", "FT"]
            add("Player", columns: keys, keys: keys, rank: ["PTS", "REB", "AST"], count: playerLimit)
        case .nfl:
            if let table = nflPlayers(players) { tables.append(table) }
        case .mlb:
            let batting = ["bat-H", "bat-HR", "bat-RBI", "bat-BB"]
            add("Batter", columns: ["H", "HR", "RBI", "BB"], keys: batting, rank: batting, count: 3)
            add("Pitcher", columns: ["IP", "K", "ER"], keys: ["pitch-IP", "pitch-SO", "pitch-ER"], rank: ["pitch-IP"], count: 2)
            add("Batter", columns: ["H", "HR", "RBI", "BB"], keys: batting, rank: batting, count: playerLimit)
        case .nhl:
            let skater = ["G", "A", "SOG"]
            let skaterRank = ["PTS"] + skater
            add("Skater", columns: skater, keys: skater, rank: skaterRank, count: 4)
            add("Goalie", columns: ["SV", "GA"], keys: ["SV", "GA"], rank: ["SV"], count: 1)
            add("Skater", columns: skater, keys: skater, rank: skaterRank, count: playerLimit)
        }
        return tables
    }

    private static func nflStat(_ value: String?) -> String {
        guard let value, !["-", "–", "—"].contains(value) else { return "" }
        return value
    }

    private static func nflPlayers(_ players: [NBAPlayerLine]) -> Self? {
        let active = players.filter { !$0.didNotPlay }
        var selected: [NBAPlayerLine] = []
        func choose(upTo limit: Int = 1, _ metric: (NBAPlayerLine) -> Int?) {
            guard selected.count < playerLimit else { return }
            let ranked = active.compactMap { player -> (NBAPlayerLine, Int)? in
                guard !selected.contains(where: { $0.id == player.id }), let value = metric(player) else { return nil }
                return (player, value)
            }.sorted { $0.1 == $1.1 ? $0.0.name < $1.0.name : $0.1 > $1.1 }
            selected.append(contentsOf: ranked.prefix(min(limit, playerLimit - selected.count)).map { $0.0 })
        }
        func scrimmageYards(_ player: NBAPlayerLine) -> Int? {
            let yards = ["RUSH", "REC"].compactMap { Int(player.stats[$0] ?? "") }
            return yards.isEmpty ? nil : yards.reduce(0, +)
        }
        choose { $0.stats["C/ATT"]?.split(separator: "/").last.flatMap { Int($0) } }
        choose { Int($0.stats["RUSH"] ?? "") }
        choose { Int($0.stats["REC"] ?? "") }
        // A game can have only one ball carrier, or one player can lead multiple categories.
        choose(upTo: playerLimit, scrimmageYards)
        guard !selected.isEmpty else { return nil }
        let rows = selected.map { player in
            let s = player.stats
            let touchdowns = ["P TD", "R TD", "C TD"].compactMap { Int(s[$0] ?? "") }
            let td = touchdowns.isEmpty ? nil : String(touchdowns.reduce(0, +))
            let values = [s["C/ATT"], s["PASS"], s["CATCH"], s["REC"], s["RUSH"], td, s["P INT"]]
            return Row(name: player.name, values: values.map(nflStat), athleteID: player.id)
        }
        return Self(title: "Player", columns: ["C/Att", "Pass Yd", "Rec", "Rec Yd", "Rush Yd", "TD", "INT"], rows: rows, centersStats: true,
                    fullColumnLabels: ["Completions/attempts", "Passing yards", "Receptions", "Receiving yards", "Rushing yards", "Touchdowns", "Interceptions thrown"])
    }

    private static func teamTable(_ sides: [NBASide], teams: [NBABoxTeam?], sport: LabSport) -> Self? {
        var headers: [String] = []
        var values = Array(repeating: [String](), count: sides.count)
        func column(_ header: String, _ cells: [String?]) {
            let displays = cells.map { sport == .nfl ? nflStat($0) : ($0.flatMap { $0.isEmpty ? nil : $0 } ?? "—") }
            guard displays.contains(where: { !$0.isEmpty && $0 != "—" }) else { return }
            headers.append(header)
            for i in sides.indices { values[i].append(displays[i]) }
        }
        func reported(_ key: String) -> [String?] {
            teams.map { team in
                guard let display = team?.stats.first(where: { $0.id == key })?.display else { return nil }
                if key == "fieldGoalPct" || key == "threePointFieldGoalPct" {
                    let number = display.trimmingCharacters(in: .whitespacesAndNewlines)
                    let digits = number.hasSuffix("%") ? String(number.dropLast()) : number
                    guard let percent = Double(digits.trimmingCharacters(in: .whitespaces)),
                          (0...100).contains(percent) else { return nil }
                    return String(Int(percent.rounded()))
                }
                return display
            }
        }
        func periods(_ prefix: String, count: Int) {
            for i in 0..<count {
                column("\(prefix)\(i + 1)", sides.map {
                    $0.quarters.indices.contains(i) && $0.quarters[i] >= 0 ? String($0.quarters[i]) : nil
                })
            }
        }

        switch sport {
        case .nba:
            let totals = zip(sides, teams).map { nbaTotals(side: $0, players: $1?.players ?? []) }
            let teamStats = ["FG%": "fieldGoalPct", "3P%": "threePointFieldGoalPct",
                             "OREB": "offensiveRebounds", "DREB": "defensiveRebounds", "PF": "fouls",
                             "AST": "assists", "STL": "steals", "BLK": "blocks", "TO": "totalTurnovers"]
            for key in ["FGM", "FG%", "3PM", "3P%", "FTM", "OREB", "DREB", "AST", "STL", "BLK", "PF", "TO"] {
                let official = teamStats[key].map(reported)
                column(key, totals.indices.map { official?[$0] ?? totals[$0][key] })
            }
            if headers.isEmpty { periods("Q", count: 4) }
        case .nfl:
            for (key, short) in [("total_yards", "Yds"), ("net_passing_yards", "Pass"), ("rushing_yards", "Rush"),
                                 ("first_downs", "1st"), ("possession_time", "TOP"), ("turnovers", "TO")] {
                column(short, reported(key))
            }
            let penalties = zip(reported("penalties"), reported("penalty_yards")).map { count, yards -> String? in
                let count = nflStat(count), yards = nflStat(yards)
                guard !count.isEmpty || !yards.isEmpty else { return nil }
                return "\(count)/\(yards)"
            }
            column("Pen/Yds", penalties)
            if headers.isEmpty { periods("Q", count: 4) }
        case .mlb:
            column("R", sides.map { $0.score.map(String.init) })
            column("H", zip(sides, reported("hits")).map { $0.hits.map(String.init) ?? $1 })
            column("E", zip(sides, reported("errors")).map { $0.errors.map(String.init) ?? $1 })
        case .nhl:
            column("SOG", reported("shots"))
            periods("P", count: 3)
        }
        guard !headers.isEmpty else { return nil }
        return Self(title: "Team", columns: headers, rows: zip(sides, values).map { Row(name: $0.abbreviation, values: $1) },
                    isTeamComparison: true, centersStats: sport == .nfl)
    }

    private struct ShootingLine {
        var made = 0
        var attempted = 0
        var percentage: String? {
            attempted > 0 ? String(Int((100 * Double(made) / Double(attempted)).rounded())) : nil
        }

        init() {}
        init?(_ text: String?) {
            guard let text else { return nil }
            let parts = text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "-" || $0 == "/" })
            guard parts.count == 2, let made = Int(parts[0]), let attempts = Int(parts[1]),
                  made >= 0, attempts >= made else { return nil }
            self.made = made
            self.attempted = attempts
        }
    }

    private static func nbaPlayerValue(_ column: String, player: NBAPlayerLine) -> String {
        switch column {
        case "FG%": ShootingLine(player.stats["FG"])?.percentage ?? "—"
        case "3P%": ShootingLine(player.stats["3PT"])?.percentage ?? "—"
        case "3PM": ShootingLine(player.stats["3PT"]).map { String($0.made) } ?? "—"
        default: player.stats[column] ?? "—"
        }
    }

    private static func nbaTotals(side: NBASide, players: [NBAPlayerLine]) -> [String: String] {
        let lines = players.filter { !$0.didNotPlay }
        guard !lines.isEmpty, Set(lines.map(\.id)).count == lines.count else { return [:] }
        func shooting(_ key: String) -> ShootingLine? {
            var total = ShootingLine()
            for player in lines {
                guard let line = ShootingLine(player.stats[key]) else { return nil }
                total.made += line.made
                total.attempted += line.attempted
            }
            return total
        }
        guard let fg = shooting("FG"), let three = shooting("3PT"), let ft = shooting("FT"),
              three.made <= fg.made, three.attempted <= fg.attempted,
              2 * fg.made + three.made + ft.made == side.score else { return [:] }
        var totals = ["FGM": String(fg.made), "3PM": String(three.made), "FTM": String(ft.made)]

        // A missing scoreless player can still change attempts and counting stats.
        // BDL records whole seconds; allow one second of rounding per player.
        let seconds = lines.compactMap { LabBoxSort.value($0.stats["MIN"], key: "MIN")?.first }
        let expected = Double(5 * (48 + 5 * max(0, side.quarters.count - 4)) * 60)
        guard seconds.count == lines.count, abs(seconds.reduce(0, +) - expected) <= Double(lines.count) else { return totals }
        totals["FG%"] = fg.percentage
        totals["3P%"] = three.percentage
        for key in ["OREB", "DREB", "AST", "STL", "BLK", "PF", "TO"] {
            let counts = lines.compactMap { Int($0.stats[key] ?? "") }
            if counts.count == lines.count && counts.allSatisfy({ $0 >= 0 }) {
                totals[key] = String(counts.reduce(0, +))
            }
        }
        return totals
    }
}

nonisolated struct LabLastGameHighlight: Equatable, Sendable {
    let playerName: String
    let athleteID: String
    let statLine: String
    let accessibilityStatLine: String

    static func summary(game: NBAGame, box: NBABoxScore?, team: NBATeam) -> Self? {
        guard game.isFinal,
              let box, box.game.id == game.id, box.game.isFinal,
              let players = box.teams.first(where: { $0.id == team.id })?.players else { return nil }
        let active = players.filter { !$0.didNotPlay }
        switch team.sport {
        case .nba: return nbaTopScorer(active)
        case .nhl: return nhlTopScorer(active)
        case .nfl: return nflQuarterback(active)
        case .mlb: return nil
        }
    }

    private static func statText(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty, !["-", "–", "—"].contains(trimmed) else { return nil }
        return trimmed
    }

    private static func statInt(_ raw: String?) -> Int? {
        guard let text = statText(raw),
              let value = LabBoxSort.value(text, key: "")?.first else { return nil }
        return Int(value.rounded())
    }

    private static func plural(_ count: Int, singular: String, plural: String) -> String {
        "\(count) \(count == 1 ? singular : plural)"
    }

    private static func nbaTopScorer(_ players: [NBAPlayerLine]) -> Self? {
        let ranked = players.compactMap { player -> (NBAPlayerLine, Int, Int, Int)? in
            guard let pts = statInt(player.stats["PTS"]), pts > 0 else { return nil }
            return (player, pts, statInt(player.stats["REB"]) ?? 0, statInt(player.stats["AST"]) ?? 0)
        }.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            if lhs.2 != rhs.2 { return lhs.2 > rhs.2 }
            if lhs.3 != rhs.3 { return lhs.3 > rhs.3 }
            return lhs.0.name < rhs.0.name
        }
        guard let (player, pts, _, _) = ranked.first else { return nil }
        var parts = ["\(pts) \(pts == 1 ? "PT" : "PTS")"]
        var spoken = [plural(pts, singular: "point", plural: "points")]
        if let reb = statInt(player.stats["REB"]) {
            parts.append("\(reb) REB")
            spoken.append(plural(reb, singular: "rebound", plural: "rebounds"))
        }
        if let ast = statInt(player.stats["AST"]) {
            parts.append("\(ast) AST")
            spoken.append(plural(ast, singular: "assist", plural: "assists"))
        }
        return Self(playerName: player.name, athleteID: player.id,
                    statLine: parts.joined(separator: ", "),
                    accessibilityStatLine: spoken.joined(separator: ", "))
    }

    private static func nhlTopScorer(_ players: [NBAPlayerLine]) -> Self? {
        let ranked = players.compactMap { player -> (NBAPlayerLine, Int, Int?, Int?, Int)? in
            guard player.position.uppercased() != "G" else { return nil }
            let goals = statInt(player.stats["G"])
            let assists = statInt(player.stats["A"])
            let points = statInt(player.stats["PTS"]) ?? ((goals != nil || assists != nil) ? (goals ?? 0) + (assists ?? 0) : nil)
            guard let pts = points, pts > 0 else { return nil }
            return (player, pts, goals, assists, statInt(player.stats["SOG"]) ?? 0)
        }.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            if (lhs.2 ?? 0) != (rhs.2 ?? 0) { return (lhs.2 ?? 0) > (rhs.2 ?? 0) }
            if (lhs.3 ?? 0) != (rhs.3 ?? 0) { return (lhs.3 ?? 0) > (rhs.3 ?? 0) }
            if lhs.4 != rhs.4 { return lhs.4 > rhs.4 }
            return lhs.0.name < rhs.0.name
        }
        guard let (player, pts, goals, assists, _) = ranked.first else { return nil }
        let ptsText = "\(pts) \(pts == 1 ? "PT" : "PTS")"
        var breakdown: [String] = []
        var spoken = [plural(pts, singular: "point", plural: "points")]
        if let goals {
            breakdown.append("\(goals)G")
            spoken.append(plural(goals, singular: "goal", plural: "goals"))
        }
        if let assists {
            breakdown.append("\(assists)A")
            spoken.append(plural(assists, singular: "assist", plural: "assists"))
        }
        let statLine = breakdown.isEmpty ? ptsText : "\(ptsText) (\(breakdown.joined(separator: ", ")))"
        return Self(playerName: player.name, athleteID: player.id,
                    statLine: statLine,
                    accessibilityStatLine: spoken.joined(separator: ", "))
    }

    private static func nflQuarterback(_ players: [NBAPlayerLine]) -> Self? {
        let ranked = players.compactMap { player -> (NBAPlayerLine, Int, Int, Int?)? in
            guard let pair = statText(player.stats["C/ATT"]) else { return nil }
            let parts = pair.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2,
                  let completions = Int(parts[0].trimmingCharacters(in: .whitespaces)),
                  let attempts = Int(parts[1].trimmingCharacters(in: .whitespaces)),
                  attempts > 0, completions >= 0, completions <= attempts else { return nil }
            return (player, completions, attempts, statInt(player.stats["PASS"]))
        }.sorted { lhs, rhs in
            if lhs.2 != rhs.2 { return lhs.2 > rhs.2 }
            if (lhs.3 ?? Int.min) != (rhs.3 ?? Int.min) { return (lhs.3 ?? Int.min) > (rhs.3 ?? Int.min) }
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            let lhsQB = lhs.0.position.uppercased() == "QB"
            let rhsQB = rhs.0.position.uppercased() == "QB"
            if lhsQB != rhsQB { return lhsQB }
            return lhs.0.name < rhs.0.name
        }
        guard let (player, completions, attempts, _) = ranked.first else { return nil }
        var parts = ["\(completions)/\(attempts)"]
        var spoken = ["\(completions) of \(attempts) completions"]
        if let yards = statText(player.stats["PASS"]) {
            parts.append("\(yards) YDS")
            if let yardValue = statInt(yards) {
                spoken.append(plural(yardValue, singular: "passing yard", plural: "passing yards"))
            } else {
                spoken.append("\(yards) passing yards")
            }
        }
        if let tds = statText(player.stats["P TD"]) {
            parts.append("\(tds) TD")
            if let tdValue = statInt(tds) {
                spoken.append(plural(tdValue, singular: "touchdown", plural: "touchdowns"))
            } else {
                spoken.append("\(tds) touchdowns")
            }
        }
        if let ints = statText(player.stats["P INT"]) {
            parts.append("\(ints) INT")
            if let intValue = statInt(ints) {
                spoken.append(plural(intValue, singular: "interception", plural: "interceptions"))
            } else {
                spoken.append("\(ints) interceptions")
            }
        }
        return Self(playerName: player.name, athleteID: player.id,
                    statLine: parts.joined(separator: ", "),
                    accessibilityStatLine: spoken.joined(separator: ", "))
    }
}

struct LabLastGameTableView: View {
    let table: LabLastGameTable
    var narrowCard = false
    let openPlayer: (String, String) -> Void
    private var footballFont: Font { narrowCard ? .caption2 : .caption }
    @Environment(\.dynamicTypeSize) private var typeSize
    private let palette = LabPadPalette()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if typeSize.usesExpandedReadingLayout {
                Text(table.title).font(.caption.bold()).foregroundStyle(palette.secondary)
                ForEach(table.rows.indices, id: \.self) { i in
                    let row = table.rows[i]
                    VStack(alignment: .leading, spacing: 2) {
                        playerName(row) { Text(row.name) }.fontWeight(table.isTeamComparison ? .semibold : .bold)
                            .foregroundStyle(palette.ink)
                        ForEach(table.columns.indices, id: \.self) { j in
                            LabeledContent(table.statLabel(j), value: row.values[j])
                        }
                    }.padding(.vertical, table.isTeamComparison ? 4 : 6)
                }
            } else if table.fullColumnLabels != nil || (narrowCard && table.centersStats) {
                footballGrid
            } else if table.columns.count >= 7 {
                let mid = (table.columns.count + 1) / 2
                ViewThatFits(in: .horizontal) {
                    compactGridOptions(table.columns.indices)
                    VStack(spacing: 3) {
                        compactGrid(0..<mid)
                        Divider()
                        compactGrid(mid..<table.columns.count)
                    }
                }
            } else {
                grid(table.columns.indices, compact: false)
            }
        }
        .font(.subheadline).monospacedDigit()
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(palette.raised.opacity(0.55), in: RoundedRectangle(cornerRadius: 5))
    }

    @ViewBuilder private func playerName<Content: View>(_ row: LabLastGameTable.Row, @ViewBuilder label: () -> Content) -> some View {
        if let id = row.athleteID {
            Button { openPlayer(id, row.name) } label: { label() }
                .buttonStyle(.plain)
                .accessibilityLabel(row.name)
                .accessibilityHint("Open player profile")
                .accessibilityIdentifier("lab.home.player.\(id)")
        } else {
            label()
        }
    }

    private var footballGrid: some View {
        let compactTeam = narrowCard && table.fullColumnLabels == nil
        let rowSpacing: CGFloat = table.isTeamComparison ? 1 : 5
        return HStack(alignment: .top, spacing: narrowCard ? 1 : 2) {
            VStack(alignment: .leading, spacing: rowSpacing) {
                Text(table.title).hubTableHeading()
                ForEach(table.rows.indices, id: \.self) { i in
                    let row = table.rows[i]
                    playerName(row) {
                        ViewThatFits(in: .horizontal) {
                            Text(row.name).fixedSize()
                            Text(LabLeaderTable.shortName(row.name)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                    .foregroundStyle(palette.ink)
                    .fontWeight(table.isTeamComparison ? nil : .semibold)
                }
            }
            .frame(minWidth: narrowCard ? (compactTeam ? 26 : 52) : 90, maxWidth: compactTeam ? nil : .infinity, alignment: .leading)
            ForEach(table.columns.indices, id: \.self) { j in
                Spacer(minLength: 0)
                VStack(spacing: rowSpacing) {
                    Text(table.columns[j]).hubTableHeading()
                    ForEach(table.rows.indices, id: \.self) { i in
                        let value = table.rows[i].values[j]
                        Text(value.isEmpty ? " " : value).monospacedDigit()
                    }
                }
                .fixedSize()
                .frame(maxWidth: narrowCard ? nil : .infinity)
            }
        }
        .font(footballFont)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityRepresentation {
            VStack {
                ForEach(table.rows.indices, id: \.self) { i in
                    let row = table.rows[i]
                    playerName(row) { Text(([row.name] + table.columns.indices.filter { !row.values[$0].isEmpty }.map { "\(table.statLabel($0)) \(row.values[$0])" }).joined(separator: ", ")) }
                }
            }
        }
    }

    @ViewBuilder private func compactGrid(_ indices: Range<Int>) -> some View {
        ViewThatFits(in: .horizontal) {
            compactGridOptions(indices)
        }
    }

    @ViewBuilder private func compactGridOptions(_ indices: Range<Int>) -> some View {
        if table.spreadsStats {
            grid(indices, compact: true, spacing: 14)
            grid(indices, compact: true, spacing: 10)
            grid(indices, compact: true, spacing: 8)
        }
        grid(indices, compact: true)
        if table.isTeamComparison && !table.centersStats {
            grid(indices, compact: true, spacing: 3)
        }
    }

    private func grid(_ indices: Range<Int>, compact: Bool, spacing: CGFloat = 6) -> some View {
        // Split stat groups repeat each player, so share the extra height between both grids.
        let playerPadding: CGFloat = indices.count < table.columns.count ? 3 : 4
        return Grid(alignment: .trailing, horizontalSpacing: spacing, verticalSpacing: 0) {
            GridRow {
                Text(table.title).frame(maxWidth: .infinity, alignment: .leading)
                ForEach(indices, id: \.self) { j in
                    let centered = table.centersStats || table.columns[j] == "MIN"
                    Text(table.columns[j]).lineLimit(1).fixedSize()
                        .frame(minWidth: compact ? 23 : 32, maxWidth: compact && table.centersStats ? .infinity : nil,
                               alignment: centered ? .center : .trailing)
                        .gridColumnAlignment(centered ? .center : .trailing)
                }
            }
            .hubTableHeading()
            .padding(.vertical, 3)
            ForEach(table.rows.indices, id: \.self) { i in
                let row = table.rows[i]
                GridRow {
                    playerName(row) {
                    ViewThatFits(in: .horizontal) {
                        Text(row.name).fixedSize()
                        Text(LabLeaderTable.shortName(row.name)).fixedSize()
                        Text(row.name).fixedSize(horizontal: false, vertical: true)
                    }
                    }
                    .foregroundStyle(palette.ink)
                    .fontWeight(table.isTeamComparison ? nil : .semibold)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(indices, id: \.self) { j in
                        Text(row.values[j]).monospacedDigit().fixedSize()
                    }
                }
                .font(compact ? .caption : .subheadline)
                .padding(.vertical, table.isTeamComparison ? 2 : playerPadding)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(([row.name] + indices.filter { !row.values[$0].isEmpty }.map { j in
                    "\(table.statLabel(j)) \(row.values[j])"
                }).joined(separator: ", "))
            }
        }
    }
}
