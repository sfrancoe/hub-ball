import SwiftUI

struct LabPadHomeStandings: View {
    let sport: LabSport
    let selected: NBATeam
    let section: NBASection<[NBAStanding]>
    private var rows: [NBAStanding] { section.value ?? [] }
    let width: CGFloat
    @AppStorage("lab.pad.homeStandings.overall") private var showsOverall = false
    let showFullStandings: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .caption) private var rankWidth: CGFloat = 22
    @ScaledMetric(relativeTo: .caption) private var recordWidth: CGFloat = 52
    @ScaledMetric(relativeTo: .caption) private var threePartRecordWidth: CGFloat = 64
    @ScaledMetric(relativeTo: .caption) private var gamesBehindWidth: CGFloat = 34
    @ScaledMetric(relativeTo: .caption) private var streakWidth: CGFloat = 28
    @ScaledMetric(relativeTo: .caption) private var columnHeaderHeight: CGFloat = 24
    private let palette = LabPadPalette()
    private let gapHeight: CGFloat = 11
    private let columnSpacing: CGFloat = 5
    private let rowInset: CGFloat = 8

    private struct Entry: Identifiable {
        let id: String
        let rank: Int
        let record: String
        let gamesBehind: String
        let streak: String
    }

    private var divisionName: String {
        guard let division = selected.division else { return "Division" }
        return sport == .mlb || sport == .nfl ? "\(selected.conference) \(division)" : division
    }

    private var divisionEntries: [Entry] {
        let groupName = sport == .nfl ? divisionName : selected.division
        let division = LabStandingsDivision.groups(rows, sport: sport, conference: selected.conference)
            .first { $0.name == groupName }
        guard let division, let leader = division.rows.first else { return [] }
        return division.rows.enumerated().map { index, row in
            entry(row, rank: index + 1, leader: leader)
        }
    }

    private var conferenceEntries: [Entry] {
        let conference = rows.filter { $0.conference == selected.conference }
            .sorted { $0.rank < $1.rank }
        guard let leader = conference.first else { return [] }
        return conference.map { entry($0, rank: $0.rank, leader: leader) }
    }

    private func entry(_ row: NBAStanding, rank: Int, leader: NBAStanding) -> Entry {
        let streak = row.streak.trimmingCharacters(in: .whitespacesAndNewlines)
        // NFL ties and NHL overtime losses carry half credit, so they cancel in wins minus losses.
        return Entry(id: row.id, rank: rank, record: sport.record(row, omitZeroTies: true),
                     gamesBehind: row.gamesBehindDivisionLeader(leader), streak: streak.isEmpty ? "—" : streak)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Standings view", selection: $showsOverall) {
                Text(divisionName).tag(false)
                Text("\(selected.conference) Overall").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("lab.pad.homeStandings.scope")
            .labPadHomeHeader()

            GeometryReader { area in
                ScrollView {
                    VStack(spacing: 0) {
                        column(scope: showsOverall ? "conference" : "division",
                               entries: showsOverall ? conferenceEntries : divisionEntries,
                               height: showsOverall ? area.size.height : nil)
                        LabPadSectionStatus(section: section).padding(.horizontal, 8)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .id(showsOverall)
            }
            fullStandingsLink
        }
        .hubBallGlassCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lab.pad.homeStandings")
    }

    private var fullStandingsLabel: some View {
        Label("Full standings", systemImage: "arrow.right")
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }

    private var fullStandingsLink: some View {
        Button(action: showFullStandings) { fullStandingsLabel.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .foregroundStyle(palette.accent)
            .accessibilityIdentifier("lab.pad.homeStandings.full")
    }

    private func column(scope: String, entries: [Entry], height: CGFloat?) -> some View {
        let defaultLimit = sport == .nfl ? 4 : 5
        let defaultRowHeight: CGFloat = typeSize.usesExpandedReadingLayout ? 44 : 32
        let rowSpace = max(0, (height ?? 0) - columnHeaderHeight)
        let compactRowHeight: CGFloat = 32
        let rowsWithoutGap = Int(rowSpace / compactRowHeight)
        let selectedIndex = entries.firstIndex { $0.id == selected.id }
        // If the selected team falls outside the consecutive rows, leave room for its row and divider.
        let fittedLimit = selectedIndex.map { $0 >= rowsWithoutGap } == true
            ? Int((rowSpace - gapHeight) / compactRowHeight) - 1 : rowsWithoutGap
        let leaders = entries.prefix(height == nil ? entries.count : max(defaultLimit, fittedLimit))
        let remaining = entries.dropFirst(leaders.count)
        let selectedEntry = remaining.first { $0.id == selected.id }
        let hasGap = selectedEntry.map { $0.id != remaining.first?.id } ?? false
        let rowCount = leaders.count + (selectedEntry == nil ? 0 : 1)
        let minimumRowHeight = leaders.count > defaultLimit ? compactRowHeight : defaultRowHeight
        let fittedRowHeight = (rowSpace - (hasGap ? gapHeight : 0)) / CGFloat(max(1, rowCount))
        let rowHeight = max(minimumRowHeight, min(34, fittedRowHeight))
        return VStack(spacing: 0) {
            if entries.isEmpty {
                if !section.loading && section.error == nil {
                    Text("Standings unavailable").font(.callout).foregroundStyle(palette.secondary)
                        .padding(12)
                }
            } else {
                columnHeadings(scope: scope)
            }
            ForEach(leaders) { entry in
                row(entry, scope: scope, height: rowHeight)
            }
            if let selectedEntry {
                if hasGap {
                    StandingsGapLine()
                        .stroke(palette.secondary, lineWidth: 1)
                        .frame(height: 5)
                        .padding(.horizontal, 12).padding(.vertical, 3)
                        .accessibilityHidden(true)
                }
                row(selectedEntry, scope: scope, height: rowHeight)
            }
        }
    }

    private func columnHeadings(scope: String) -> some View {
        HStack(spacing: columnSpacing) {
            Text("Team")
                .padding(.leading, rankWidth + columnSpacing)
                .frame(maxWidth: .infinity, alignment: .leading)
            statColumns(record: "Record", gamesBehind: "GB", streak: "Strk")
        }
        .hubTableHeading()
        .padding(.horizontal, rowInset)
        .frame(minHeight: columnHeaderHeight)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Team, Record, Games behind, Streak")
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("lab.pad.homeStandings.\(scope).columns")
    }

    private func statColumns(record: String, gamesBehind: String, streak: String) -> some View {
        let usableWidth = width - 2 * rowInset - 4 * columnSpacing
        let minimumRecordWidth = sport == .nhl || sport == .nfl ? threePartRecordWidth : recordWidth
        return HStack(spacing: columnSpacing) {
            Text(record).frame(width: max(minimumRecordWidth, usableWidth * 0.24))
            Text(gamesBehind).frame(width: max(gamesBehindWidth, usableWidth * 0.15))
            Text(streak).frame(width: max(streakWidth, usableWidth * 0.15))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }

    private func row(_ entry: Entry, scope: String, height: CGFloat) -> some View {
        let team = sport.team(entry.id)
        let teamName = team?.city ?? entry.id
        let isSelected = entry.id == selected.id
        return LabTeamLink(sport: sport, teamID: entry.id, identifier: "\(sport.key).pad.homeStanding.\(scope).\(entry.id)") {
            HStack(spacing: columnSpacing) {
                Text(entry.rank, format: .number).font(.caption.monospacedDigit())
                    .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(palette.secondary).frame(width: rankWidth, alignment: .trailing)
                Group {
                    if typeSize.usesExpandedReadingLayout {
                        Text(teamName).fixedSize(horizontal: false, vertical: true)
                    } else {
                        ViewThatFits(in: .horizontal) {
                            Text(teamName).fixedSize(horizontal: true, vertical: false)
                            Text(teamName).font(.caption).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                    .fontWeight(isSelected ? .semibold : .medium)
                    .foregroundStyle(palette.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                statColumns(record: entry.record, gamesBehind: entry.gamesBehind, streak: entry.streak)
                    .monospacedDigit()
            }
            .font(.subheadline)
            .padding(.horizontal, rowInset).padding(.vertical, 3)
            .frame(minHeight: height)
            .background(isSelected ? HubBallTheme.activeRowHighlight : .clear, in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 4)
        }
        .accessibilityLabel("\(entry.rank), \(team?.fullName ?? teamName), Record \(entry.record), Games behind \(entry.gamesBehind), Streak \(entry.streak)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct LabPadStandings: View {
    let session: NBASession
    let width: CGFloat
    let teamPicker: LabPadTeamPicker
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var mode = "Division"
    private var palette: LabPadPalette { LabPadPalette() }
    private var scopePicker: some View {
        Picker("Standings view", selection: $mode) {
            Text("Division").tag("Division")
            Text("Conference").tag("Conference")
        }
        .pickerStyle(.segmented)
        .frame(idealWidth: 250, maxWidth: 280)
        .accessibilityIdentifier("lab.pad.standings.scope")
    }

    var body: some View {
        let leaders = session.sport == .nfl ? LabStandingsDivision.leaderIDs(session.standings.value ?? [], sport: .nfl) : []
        let division = mode == "Division"
        let paired = !typeSize.usesExpandedReadingLayout && width >= (division ? 610 : 940)
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) {
                    teamPicker.fixedSize(horizontal: true, vertical: false)
                    scopePicker.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 6) { teamPicker; scopePicker }
            }
            LabPadSectionStatus(section: session.standings)
            let layout = paired
                ? AnyLayout(HStackLayout(alignment: .top, spacing: division ? 14 : 24))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            layout {
                ForEach(session.sport.conferences, id: \.self) { conference in
                    VStack(alignment: .leading, spacing: division ? 10 : 16) {
                        Text(conferenceTitle(conference)).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        if division {
                            ForEach(LabStandingsDivision.groups(session.standings.value ?? [], sport: session.sport, conference: conference)) { group in
                                LabPadStandingTable(session: session, rows: group.rows, divisionLeaders: leaders, divisionName: group.name,
                                                    narrowDivision: paired && width < 900)
                                    .labPadPanel(padding: 8)
                            }
                        } else {
                            LabPadStandingTable(session: session, rows: (session.standings.value ?? []).filter { $0.conference == conference }.sorted { $0.rank < $1.rank },
                                                divisionLeaders: leaders)
                                .labPadPanel()
                        }
                    }.frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            Text(session.sport == .nhl
                 ? "W–L–OT: wins, regulation losses and overtime/shootout losses. PTS: standings points. Source record tiebreaks are not official playoff seeds."
                 : "Current source standings, not clinched playoff berths. Division groups retain the source’s conference tiebreak order.")
                .font(.footnote).foregroundStyle(palette.secondary)
        }.accessibilityElement(children: .contain).accessibilityIdentifier("lab.pad.standings")
    }
    private func conferenceTitle(_ value: String) -> String {
        value == "East" || value == "West" ? "\(value)ern Conference" : value
    }
}

struct LabPadStandingTable: View {
    let session: NBASession
    let rows: [NBAStanding]
    let divisionLeaders: Set<String>
    var divisionName: String?
    var narrowDivision = false
    private var division: Bool { divisionName != nil }
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.hubContentWidth) private var width
    private var palette: LabPadPalette { LabPadPalette() }
    private var stacksRows: Bool { typeSize.usesExpandedReadingLayout || width < 455 }
    private var metricTitle: String { session.sport == .nfl ? "PCT" : session.sport.standingsMetric }
    var body: some View {
        VStack(spacing: 0) {
            if let divisionName, stacksRows || rows.isEmpty { divisionHeading(divisionName) }
            if rows.isEmpty {
                Text("Standings are unavailable. Pull to refresh.")
                    .font(.callout).foregroundStyle(palette.secondary).padding(.vertical, 12)
            }
            if !rows.isEmpty && !stacksRows {
                HStack(spacing: 8) {
                    Group {
                        if let divisionName { divisionHeading(divisionName) }
                        else { Text("TEAM").hubTableHeading() }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Text(session.sport == .nhl ? "W–L–OT" : session.sport == .nfl ? "W–L–T" : "W–L").hubTableHeading().frame(width: recordWidth)
                    Text(metricTitle).hubTableHeading().frame(width: metricWidth)
                    Text("STRK").hubTableHeading().frame(width: streakWidth)
                }.padding(.horizontal, 8).padding(.vertical, division ? 4 : 12)
            }
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if session.sport == .nba, !division, let title = row.nbaConferenceDividerTitle {
                    Text(title)
                        .font(.caption2.bold()).tracking(0.7)
                        .foregroundStyle(palette.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.raised)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("nba.pad.cutoff.\(row.conference).\(row.rank)")
                }
                LabTeamLink(sport: session.sport, teamID: row.id) {
                    Group {
                        if stacksRows {
                            VStack(alignment: .leading, spacing: 8) {
                                teamName(row, rank: division ? index + 1 : row.rank)
                                Text("\(session.sport.record(row)) · \(metric(row)) \(metricTitle) · \(row.streak)").font(.body.monospacedDigit())
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            HStack(spacing: 8) {
                                teamName(row, rank: division ? index + 1 : row.rank).frame(maxWidth: .infinity, alignment: .leading)
                                Text(session.sport.record(row))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                    .frame(width: recordWidth)
                                Text(metric(row)).foregroundStyle(palette.secondary).frame(width: metricWidth)
                                Text(row.streak).foregroundStyle(row.streak.hasPrefix("W") ? palette.accent : palette.secondary).frame(width: streakWidth)
                            }.font(.subheadline.monospacedDigit())
                        }
                    }
                    .padding(.horizontal, 8).padding(.vertical, division && !stacksRows ? 3 : 9)
                    .frame(maxWidth: .infinity, minHeight: narrowDivision ? 36 : 44)
                    .background(row.id == session.team.id ? HubBallTheme.activeRowHighlight : .clear, in: RoundedRectangle(cornerRadius: 7))
                }
                .accessibilityIdentifier("\(session.sport.key).pad.standing.\(row.id)")
                Divider().overlay(palette.line)
            }
        }
    }
    private var recordWidth: CGFloat { narrowDivision ? (session.sport == .nhl ? 74 : 60) : 82 }
    private var metricWidth: CGFloat { narrowDivision ? 42 : 50 }
    private var streakWidth: CGFloat { narrowDivision ? 32 : 44 }

    private func divisionHeading(_ name: String) -> some View {
        Text(name).font(.headline).accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func teamName(_ row: NBAStanding, rank: Int) -> some View {
        HStack(spacing: 8) {
            Text("\(rank)").font(.caption.monospacedDigit()).foregroundStyle(palette.secondary).frame(minWidth: 18)
            if let team = session.sport.team(row.id) {
                Image(team.logoAssetName).resizable().scaledToFit().frame(width: 21, height: 21).accessibilityHidden(true)
            }
            Text(narrowDivision ? session.sport.team(row.id)?.name ?? row.id : session.sport.team(row.id)?.fullName ?? row.id)
                .fontWeight(row.id == session.team.id ? .semibold : .regular)
                .foregroundStyle(palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            if divisionLeaders.contains(row.id) {
                Text("D").font(.caption.bold()).foregroundStyle(palette.accent)
                    .fixedSize().accessibilityLabel("Division leader")
            }
        }
    }
    private func metric(_ row: NBAStanding) -> String {
        if session.sport == .nfl { return row.pct }
        if division, session.sport != .nhl, let leader = rows.first { return row.gamesBehindDivisionLeader(leader) }
        return session.sport.metric(row)
    }
}
