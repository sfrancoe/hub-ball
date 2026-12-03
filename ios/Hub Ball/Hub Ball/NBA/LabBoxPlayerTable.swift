import SwiftUI

nonisolated enum LabStatTableStyle {
    static let columnWidth = 38.0
    static let rowHeight = 30.0
    static let headerHeight = 36.0
    static let fontSize = 13.0
}

nonisolated enum LabBoxSort {
    // Shooting pairs sort by makes, then attempts. Clock minutes sort by elapsed time.
    static func value(_ text: String?, key: String) -> [Double]? {
        guard let text else { return nil }
        let clean = text.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "−", with: "-")
        if key == "MIN", clean.contains(":") {
            let parts = clean.split(separator: ":").compactMap { Double($0) }
            return parts.count == 2 ? [parts[0] * 60 + parts[1]] : nil
        }
        if ["FG", "3PT", "FT"].contains(key), clean.contains("-") || clean.contains("/") {
            let parts = clean.split(whereSeparator: { $0 == "-" || $0 == "/" }).compactMap { Double($0) }
            return parts.count == 2 ? parts : nil
        }
        guard let number = Double(clean), number.isFinite else { return nil }
        return [key == "MIN" ? number * 60 : number]
    }

    static func rows(_ players: [NBAPlayerLine], key: String, ascending: Bool) -> [NBAPlayerLine] {
        players.sorted { lhs, rhs in
            if key != "name" {
                let left = lhs.didNotPlay ? nil : value(lhs.stats[key], key: key)
                let right = rhs.didNotPlay ? nil : value(rhs.stats[key], key: key)
                if let left, let right, left != right {
                    return ascending ? left.lexicographicallyPrecedes(right) : right.lexicographicallyPrecedes(left)
                }
                if (left == nil) != (right == nil) { return left != nil }
            }
            let order = lhs.name.localizedStandardCompare(rhs.name)
            if order != .orderedSame { return key == "name" && !ascending ? order == .orderedDescending : order == .orderedAscending }
            return lhs.id < rhs.id
        }
    }
}

struct LabBoxPlayerTable: View {
    let players: [NBAPlayerLine]
    let columns: [(String, String)]
    let sport: String
    let openPlayer: (NBAPlayerLine) -> Void
    @State private var sort: String
    @State private var ascending: Bool
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight = LabStatTableStyle.rowHeight
    @ScaledMetric(relativeTo: .subheadline) private var fontSize = LabStatTableStyle.fontSize
    @ScaledMetric(relativeTo: .caption) private var columnWidth = LabStatTableStyle.columnWidth
    @ScaledMetric(relativeTo: .caption) private var headerHeight = LabStatTableStyle.headerHeight

    init(players: [NBAPlayerLine], columns: [(String, String)], sport: String, openPlayer: @escaping (NBAPlayerLine) -> Void) {
        self.players = players
        self.columns = columns
        self.openPlayer = openPlayer
        self.sport = sport
        _sort = State(initialValue: sport == "nba" ? "PTS" : "name")
        _ascending = State(initialValue: sport != "nba")
    }

    var body: some View {
        let rows = LabBoxSort.rows(players, key: sort, ascending: ascending)
        GeometryReader { geometry in
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) {
                    header("name", label: "Player name", title: "PLAYER").frame(height: headerHeight)
                    ForEach(rows) { player in
                        let short = LabLeaderTable.shortName(player.name)
                        let duplicate = players.contains { $0.id != player.id && LabLeaderTable.shortName($0.name) == short }
                        Button { openPlayer(player) } label: {
                        Text(duplicate ? player.name : short)
                            .font(.system(size: fontSize)).lineLimit(1).minimumScaleFactor(0.6)
                            .padding(.horizontal, 5)
                            .frame(maxWidth: .infinity, minHeight: rowHeight, maxHeight: rowHeight, alignment: .leading)
                            .background(AppColor.nightRaised).overlay(alignment: .bottom) { Divider() }
                        }
                            .buttonStyle(.plain)
                            .accessibilityHint("Open player profile")
                            .accessibilityLabel(player.name + ", " + player.position + (player.didNotPlay ? ", Did not play" : ""))
                            .accessibilityIdentifier("\(sport).box.player.\(player.id)")
                    }
                }.frame(width: min(geometry.size.width * 0.38, 185)).clipped()
                .overlay(alignment: .trailing) { Rectangle().fill(AppColor.rule).frame(width: 1) }
                ScrollView(.horizontal) {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            ForEach(columns, id: \.0) { key, label in
                                let title = sport == "nfl" && key == "REC" ? "REC YDS" : key
                                header(key, label: label, title: title).frame(width: width(for: key), height: headerHeight)
                            }
                        }
                        ForEach(rows) { player in
                            HStack(spacing: 0) {
                                ForEach(columns, id: \.0) { key, label in
                                    let value = player.didNotPlay ? "—" : player.stats[key] ?? "—"
                                    Text(value).font(.system(size: fontSize).monospacedDigit())
                                        .lineLimit(1).minimumScaleFactor(0.6)
                                        .foregroundStyle(sort == key ? AppColor.bone : AppColor.boneDim)
                                        .frame(width: width(for: key), height: rowHeight)
                                        .accessibilityLabel("\(player.name), \(label), \(value)")
                                        .accessibilityIdentifier("\(sport).box.cell.\(player.id).\(key)")
                                }
                            }.background(AppColor.nightRaised).overlay(alignment: .bottom) { Divider() }
                        }
                    }
                }.accessibilityIdentifier("\(sport).box.statistics")
            }
        }.frame(height: headerHeight + rowHeight * CGFloat(rows.count))
    }

    private func width(for key: String) -> CGFloat {
        sport == "nfl" && key == "REC" ? columnWidth * 1.6 : columnWidth
    }

    private func header(_ key: String, label: String, title: String) -> some View {
        NBAPlayerSortHeader(title: title, label: label, selected: sort == key, ascending: ascending) {
            if sort == key { ascending.toggle() }
            else { sort = key; ascending = key == "name" }
        }
        .accessibilityIdentifier("\(sport).box.column.\(key)")
        .accessibilityHint(sport == "nba" && ["FG", "3PT", "FT"].contains(key) ? "Sort by made shots, then attempts" : "Tap to reverse sort order")
    }
}
