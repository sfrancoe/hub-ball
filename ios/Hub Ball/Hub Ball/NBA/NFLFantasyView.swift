import SwiftUI

struct NFLFantasyView: View {
    let session: NBASession
    let scope: Int
    @AppStorage("lab.nfl.fantasy.scoring") private var scoring = NFLFantasyScoring.ppr
    @State private var position = "Players"
    @State private var search = ""
    @State private var sort = "total"
    @State private var ascending = false
    @State private var limit = 50
    @State private var selected: LabPlayerSelection?
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 24
    @ScaledMetric(relativeTo: .subheadline) private var fontSize = LabStatTableStyle.fontSize
    @ScaledMetric(relativeTo: .caption) private var columnWidth: CGFloat = 53
    @ScaledMetric(relativeTo: .caption) private var headerHeight = LabStatTableStyle.headerHeight
    private var columns: [String] {
        let latestWeek = session.displayedFantasy?.players.flatMap { $0.weeks.keys }.max() ?? 0
        let weeks = latestWeek > 0 ? (1...latestWeek).reversed().map(String.init) : []
        return ["total", "average"] + weeks
    }
    private func title(_ key: String) -> String { key == "total" ? "TOTAL" : key == "average" ? "AVG" : "W\(key)" }
    private func label(_ key: String) -> String { key == "total" ? "Reported season total" : key == "average" ? "Average per reported week" : "Week \(key)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Fantasy scoring", selection: $scoring) {
                ForEach(NFLFantasyScoring.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityIdentifier("nfl.fantasy.scoring")
            HStack {
                Menu {
                    ForEach(["Players", "QB", "RB", "WR", "TE", "K", "DST"], id: \.self) { value in
                        Button(value == "DST" ? "D/ST" : value) { position = value; limit = 50 }
                    }
                } label: {
                    Label(position == "DST" ? "D/ST" : position == "Players" ? "All players" : position, systemImage: "line.3.horizontal.decrease")
                }
                .accessibilityLabel("Fantasy position, \(position)")
                .accessibilityIdentifier("nfl.fantasy.position")
                Spacer(minLength: 4)
                Menu {
                    ForEach(columns, id: \.self) { key in
                        Button(label(key)) { sort = key; ascending = false; limit = 50 }
                    }
                } label: {
                    Text("Sort: \(sort == "total" ? "Total" : sort == "average" ? "Average" : "Week \(sort)")")
                }
                .accessibilityIdentifier("nfl.fantasy.sort")
                Button { ascending.toggle() } label: { Image(systemName: ascending ? "arrow.up" : "arrow.down") }
                    .accessibilityLabel(ascending ? "Lowest fantasy points first" : "Highest fantasy points first")
                    .accessibilityIdentifier("nfl.fantasy.direction")
            }
            .font(.caption.weight(.semibold)).tint(AppColor.amber)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            TextField("Search players or teams", text: $search)
                .font(.subheadline).padding(8).background(AppColor.nightRaised, in: RoundedRectangle(cornerRadius: 6))
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .accessibilityIdentifier("nfl.fantasy.search")
            NBASectionStatus(section: session.fantasy)
            if let snapshot = session.displayedFantasy {
                Text("\(String(snapshot.season)) · Regular season · \(scoring.title)")
                    .font(.caption.weight(.semibold)).foregroundStyle(AppColor.boneMuted)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                if snapshot.players.contains(where: { $0.weeks.values.joined().contains { $0.provisional == true } }) {
                    Text("~ Estimated from the game box score")
                        .font(.caption2).foregroundStyle(AppColor.amber)
                }
                if !snapshot.complete {
                    Text("\(snapshot.loadedWeeks.count) of \(snapshot.expectedWeeks.count) weeks loaded. Totals and rankings are partial.")
                        .font(.caption).foregroundStyle(AppColor.amber)
                }
                let rows = snapshot.rows(team: session.team, scope: scope, position: position, search: search,
                                         scoring: scoring, sort: sort, ascending: ascending)
                if rows.isEmpty {
                    Text(search.isEmpty ? "No fantasy results reported for this selection yet." : "No matching fantasy players.")
                        .font(.subheadline).foregroundStyle(AppColor.boneDim)
                } else {
                    table(snapshot, rows: Array(rows.prefix(limit)))
                    Text("\(min(limit, rows.count)) of \(rows.count) \(position == "DST" ? "defenses" : "players") · Tap a column to sort")
                        .font(.caption2).foregroundStyle(AppColor.boneMuted)
                    if rows.count > limit {
                        Button("Show 50 more") { limit += 50 }
                            .font(.subheadline).foregroundStyle(AppColor.amber).frame(maxWidth: .infinity, minHeight: 44)
                            .accessibilityIdentifier("nfl.fantasy.more")
                    }
                }
                DisclosureGroup("Scoring & data notes") {
                    Text("TOTAL sums reported weeks; AVG is per reported week. BYE means no scheduled game; — means no reported points. Teams follow each player's latest reported fantasy appearance; totals include earlier teams. During games, ~ marks estimates, including totals and averages that use them. Some scoring plays and kick distances appear only in official results. Official scores can be corrected after a game. Scores use BALLDONTLIE's rules, which may differ from your league.")
                        .font(.caption2).foregroundStyle(AppColor.boneDim)
                }
                .font(.caption).foregroundStyle(AppColor.boneMuted)
            }
            if session.fantasy.error != nil {
                Button("Retry fantasy results") { Task { _ = await session.load("fantasy", force: true) } }
                    .font(.subheadline).foregroundStyle(AppColor.amber).frame(minHeight: 44)
            }
        }
        .onChange(of: scope) { _, _ in limit = 50 }
        .onChange(of: search) { _, _ in limit = 50 }
        .sheet(item: $selected) { LabPlayerProfileView(selection: $0, session: session) }
    }

    private func table(_ snapshot: NFLFantasySnapshot, rows: [NFLFantasyPlayer]) -> some View {
        GeometryReader { geometry in
            let width = min(geometry.size.width * (typeSize.usesExpandedReadingLayout ? 0.54 : 0.45), 230)
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) {
                    Text(position == "DST" ? "D/ST" : "PLAYER").font(.caption2.weight(.bold))
                        .frame(width: width, height: headerHeight, alignment: .leading)
                    ForEach(rows) { row in
                        let short = LabLeaderTable.shortName(row.name)
                        let duplicate = rows.contains { $0.id != row.id && $0.name != row.name && LabLeaderTable.shortName($0.name) == short }
                        let name = row.position == "DST" ? row.name : duplicate ? row.name : short
                        let detail = row.position == "DST" ? "" : "· \(LabSport.nfl.team(row.teamID)?.abbreviation ?? "") \(row.position)"
                        Button {
                            selected = LabPlayerSelection(row: .init(athleteID: row.id, teamID: row.teamID, name: row.name, stats: [:]), sport: .nfl)
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                Text(name).font(.system(size: fontSize)).foregroundStyle(AppColor.bone)
                                    .lineLimit(1).minimumScaleFactor(0.5).allowsTightening(true)
                                if !detail.isEmpty {
                                    Text(detail).font(.system(size: min(max(10, fontSize * 0.8), 16)))
                                        .foregroundStyle(AppColor.boneMuted)
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                            }
                            .lineLimit(1).minimumScaleFactor(0.65)
                            .padding(.horizontal, 5).frame(width: width, height: rowHeight, alignment: .leading)
                            .background(AppColor.nightRaised)
                            .overlay(alignment: .bottom) { Rectangle().fill(AppColor.rule).frame(height: 0.5) }
                        }
                        .buttonStyle(.plain).disabled(row.position == "DST")
                        .accessibilityLabel("\(row.name), \(row.position), \(LabSport.nfl.team(row.teamID)?.fullName ?? "")")
                        .accessibilityIdentifier("nfl.fantasy.player.\(row.id)")
                    }
                }.frame(width: width).clipped()
                ScrollView(.horizontal) {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            ForEach(columns, id: \.self) { key in
                                NBAPlayerSortHeader(title: title(key), label: label(key), selected: sort == key, ascending: ascending) {
                                    if sort == key { ascending.toggle() } else { sort = key; ascending = false }
                                }
                                .frame(width: columnWidth, height: headerHeight)
                                .accessibilityIdentifier("nfl.fantasy.column.\(key)")
                            }
                        }
                        ForEach(rows) { row in
                            HStack(spacing: 0) {
                                ForEach(columns, id: \.self) { key in
                                    let value = snapshot.display(row, column: key, scoring: scoring)
                                    Text(value).font(.system(size: fontSize).monospacedDigit())
                                        .lineLimit(1).minimumScaleFactor(0.6)
                                        .foregroundStyle(sort == key ? AppColor.bone : AppColor.boneDim)
                                        .frame(width: columnWidth, height: rowHeight)
                                        .background(sort == key ? AppColor.amber.opacity(0.05) : AppColor.nightRaised)
                                        .accessibilityLabel("\(row.name), \(label(key)), \(value)")
                                        .accessibilityIdentifier("nfl.fantasy.cell.\(row.id).\(key)")
                                }
                            }.overlay(alignment: .bottom) { Rectangle().fill(AppColor.rule).frame(height: 0.5) }
                        }
                    }.padding(.bottom, 5)
                }.accessibilityIdentifier("nfl.fantasy.table")
            }
        }
        .frame(height: headerHeight + rowHeight * CGFloat(rows.count) + 5)
    }
}
