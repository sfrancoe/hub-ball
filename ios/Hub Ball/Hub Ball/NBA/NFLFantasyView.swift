import SwiftUI

struct NFLFantasyView: View {
    let session: NBASession
    var teamID: Binding<String>? = nil
    var tabletSize: CGSize? = nil
    @State private var showingTeams = false
    @State private var scope = 0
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
    private var isPad: Bool { tabletSize != nil || UIDevice.current.userInterfaceIdiom == .pad }
    private var columns: [String] {
        let latestWeek = session.displayedFantasy?.players.flatMap { $0.weeks.keys }.max() ?? 0
        let weeks = latestWeek > 0 ? (1...latestWeek).reversed().map(String.init) : []
        return ["total", "average"] + weeks
    }
    private func title(_ key: String) -> String { key == "total" ? "TOTAL" : key == "average" ? "AVG" : "W\(key)" }
    private func label(_ key: String) -> String { key == "total" ? "Reported season total" : key == "average" ? "Average per reported week" : "Week \(key)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let tabletSize, let teamID {
                tabletScope(size: tabletSize, teamID: teamID)
            } else if let teamID {
                LabTeamScopePicker(team: session.team, teamID: teamID, scope: $scope, identifier: "fantasy")
            } else {
                Picker("Fantasy scope", selection: $scope) {
                    Text("Team").tag(0)
                    Text(session.team.conference).tag(1)
                    Text("NFL").tag(2)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("nfl.fantasy.scope")
            }
            Picker("Fantasy scoring", selection: $scoring) {
                ForEach(NFLFantasyScoring.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityIdentifier("nfl.fantasy.scoring")
            positionTiles
            if isPad {
                HStack {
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
            }
            TextField("Search players or teams", text: $search)
                .font(.subheadline).padding(8).background(AppColor.nightRaised, in: RoundedRectangle(cornerRadius: 6))
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .accessibilityIdentifier("nfl.fantasy.search")
            NBASectionStatus(section: session.fantasy)
            if let snapshot = session.displayedFantasy {
                if isPad {
                    Text("\(String(snapshot.season)) · Regular season · \(scoring.title)")
                        .font(.caption.weight(.semibold)).foregroundStyle(AppColor.boneMuted)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                }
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
        .onChange(of: position) { _, _ in limit = 50 }
        .onChange(of: search) { _, _ in limit = 50 }
        .sheet(item: $selected) { LabPlayerProfileView(selection: $0, session: session) }
    }

    private func scopeTile(selected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(Color.white.opacity(selected ? 0.20 : 0.07))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(selected ? 0.32 : 0.12)) }
    }

    private func tabletScope(size: CGSize, teamID: Binding<String>) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                Button { scope = 0 } label: {
                    HStack(spacing: 8) {
                        Image(session.team.logoAssetName).resizable().scaledToFit()
                            .frame(width: 28, height: 28).accessibilityHidden(true)
                        Text(session.team.fullName).font(.headline)
                            .lineLimit(2).minimumScaleFactor(0.8)
                    }
                    .padding(.leading, 12).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(session.team.fullName)
                .accessibilityAddTraits(scope == 0 ? .isSelected : [])
                .accessibilityIdentifier("nfl.fantasy.scope.0")
                Button { showingTeams = true } label: {
                    Image(systemName: "chevron.down").font(.subheadline.weight(.semibold))
                        .foregroundStyle(HubBallTheme.accentBlue)
                        .frame(width: 44, height: 60).contentShape(Rectangle())
                }
                .accessibilityLabel("Switch team")
                .accessibilityValue(session.team.fullName)
                .accessibilityIdentifier("lab.pad.chooseTeam")
                .popover(isPresented: $showingTeams) {
                    LabPadTeamMenu(sport: session.sport, teamID: session.team.id,
                                   width: min(600, max(0, size.width - 40)),
                                   availableHeight: min(560, max(0, size.height * 0.65)),
                                   close: { showingTeams = false }, select: { id in
                        showingTeams = false
                        scope = 0
                        teamID.wrappedValue = id
                    })
                    .presentationCompactAdaptation(.popover)
                }
            }
            .frame(width: max(180, size.width * 0.36))
            .background { scopeTile(selected: scope == 0) }
            ForEach(1...2, id: \.self) { value in
                Button { scope = value } label: {
                    Text(value == 1 ? session.team.conference : "NFL")
                        .font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(width: max(64, size.width * 0.18), height: 60)
                        .contentShape(Rectangle())
                }
                .background { scopeTile(selected: scope == value) }
                .accessibilityAddTraits(scope == value ? .isSelected : [])
                .accessibilityIdentifier("nfl.fantasy.scope.\(value)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .buttonStyle(.plain)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nfl.fantasy.scope")
    }

    private var positionTiles: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8),
                                 count: typeSize.usesExpandedReadingLayout ? 4 : 7), spacing: 8) {
            ForEach(["Players", "QB", "RB", "WR", "TE", "K", "DST"], id: \.self) { value in
                Button { position = value } label: {
                    Text(value == "Players" ? "All" : value == "DST" ? "D/ST" : value)
                        .font(isPad ? .subheadline.weight(.semibold) : .system(size: 13, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background { scopeTile(selected: position == value) }
                .accessibilityLabel(value == "Players" ? "All players" : value == "DST" ? "D/ST" : value)
                .accessibilityAddTraits(position == value ? .isSelected : [])
                .accessibilityIdentifier("nfl.fantasy.position.\(value)")
            }
        }
        .accessibilityIdentifier("nfl.fantasy.positions")
    }

    private func table(_ snapshot: NFLFantasySnapshot, rows: [NFLFantasyPlayer]) -> some View {
        GeometryReader { geometry in
            let width = min(geometry.size.width * (typeSize.usesExpandedReadingLayout ? 0.54 : 0.45), 230)
            let available = max(0, geometry.size.width - width)
            // Fill the tablet viewport with equally spaced columns. Keep a readable
            // minimum and horizontal scrolling when the season has more weeks.
            let minimumColumnWidth = max(columnWidth, 64)
            let visibleColumns = min(columns.count, max(1, Int(available / minimumColumnWidth)))
            let statWidth = isPad ? max(minimumColumnWidth, available / CGFloat(visibleColumns)) : columnWidth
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
                                .frame(width: statWidth, height: headerHeight)
                                .accessibilityIdentifier("nfl.fantasy.column.\(key)")
                            }
                        }
                        ForEach(rows) { row in
                            HStack(spacing: 0) {
                                ForEach(columns, id: \.self) { key in
                                    let value = snapshot.display(row, column: key, scoring: scoring, fractionDigits: isPad ? 1 : 2)
                                    Text(value).font(.system(size: fontSize).monospacedDigit())
                                        .lineLimit(1).minimumScaleFactor(0.6)
                                        .foregroundStyle(sort == key ? AppColor.bone : AppColor.boneDim)
                                        .frame(width: statWidth, height: rowHeight)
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
