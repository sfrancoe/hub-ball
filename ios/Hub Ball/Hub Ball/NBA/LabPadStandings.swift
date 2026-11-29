import SwiftUI

struct LabPadHomeStandings: View {
    let sport: LabSport
    let selected: NBATeam
    let section: NBASection<[NBAStanding]>
    private var rows: [NBAStanding] { section.value ?? [] }
    let width: CGFloat
    let minimumHeight: CGFloat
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

    private var sideBySide: Bool { width >= 490 && !typeSize.usesExpandedReadingLayout }
    private var columnWidth: CGFloat { sideBySide ? (width - 1) / 2 : width }
    private let standingsLinkHeight: CGFloat = 44

    var body: some View {
        let layout = sideBySide
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 1))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        let border = RoundedRectangle(cornerRadius: 10)
        layout {
            VStack(spacing: 0) {
                column(divisionName, scope: "division", entries: divisionEntries)
                LabPadSectionStatus(section: section).padding(.horizontal, 8)
                if sideBySide {
                    fullStandingsLabel.hidden().accessibilityHidden(true)
                } else {
                    fullStandingsLink
                }
            }
            .frame(width: columnWidth, alignment: .top)
            .frame(minHeight: sideBySide ? nil : minimumHeight * 0.58, alignment: .top)
            column("\(selected.conference) Overall", scope: "conference", entries: conferenceEntries, height: sideBySide ? minimumHeight : 0)
                .frame(width: columnWidth)
        }
        .frame(minHeight: minimumHeight, alignment: .top)
        .background(palette.panel)
        .overlay {
            if sideBySide { Rectangle().fill(palette.line).frame(width: 1).allowsHitTesting(false) }
        }
        .overlay(alignment: .bottomLeading) {
            if sideBySide { fullStandingsLink.frame(width: columnWidth) }
        }
        .clipShape(border)
        .overlay { border.strokeBorder(palette.line).allowsHitTesting(false) }
    }

    private var fullStandingsLabel: some View {
        Label("Full standings", systemImage: "arrow.right")
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: standingsLinkHeight, alignment: .leading)
    }

    private var fullStandingsLink: some View {
        Button(action: showFullStandings) { fullStandingsLabel.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .foregroundStyle(palette.accent)
            .accessibilityIdentifier("lab.pad.homeStandings.full")
    }

    private func column(_ title: String, scope: String, entries: [Entry], height: CGFloat? = nil) -> some View {
        let defaultLimit = sport == .nfl ? 4 : 5
        let defaultRowHeight: CGFloat = typeSize.usesExpandedReadingLayout ? 44 : 32
        let rowSpace = max(0, (height ?? 0) - LabPadHomePanelHeader.minimumHeight - columnHeaderHeight)
        let compactRowHeight: CGFloat = 30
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
        let rowHeight = max(minimumRowHeight, fittedRowHeight)
        return VStack(spacing: 0) {
            LabPadHomePanelHeader(title: title, identifier: "lab.pad.homeStandings.\(scope)")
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
        .font(.caption.weight(.semibold))
        .foregroundStyle(palette.secondary)
        .padding(.horizontal, rowInset)
        .frame(minHeight: columnHeaderHeight)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Team, Record, Games behind, Streak")
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("lab.pad.homeStandings.\(scope).columns")
    }

    private func statColumns(record: String, gamesBehind: String, streak: String) -> some View {
        let usableWidth = columnWidth - 2 * rowInset - 4 * columnSpacing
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
                    .foregroundStyle(isSelected ? palette.accent : palette.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                statColumns(record: entry.record, gamesBehind: entry.gamesBehind, streak: entry.streak)
                    .monospacedDigit()
            }
            .font(.subheadline)
            .padding(.horizontal, rowInset).padding(.vertical, 3)
            .frame(minHeight: height)
            .background(isSelected ? palette.accent.opacity(0.11) : .clear)
        }
        .accessibilityLabel("\(entry.rank), \(team?.fullName ?? teamName), Record \(entry.record), Games behind \(entry.gamesBehind), Streak \(entry.streak)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct LabPadStandings: View {
    let session: NBASession
    let width: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var mode = "Conference"
    private var palette: LabPadPalette { LabPadPalette() }
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Picker("Standings view", selection: $mode) {
                Text("Conference").tag("Conference"); Text("Division").tag("Division")
            }.pickerStyle(.segmented).frame(maxWidth: 440).accessibilityIdentifier("lab.pad.standings.scope")
            if let row = session.standing {
                VStack(alignment: .leading, spacing: 8) {
                    Text(session.team.fullName).font(.title2.bold())
                    Text("\(session.sport.record(row)) · #\(row.rank) in \(row.conference) · \(row.streak)")
                        .font(.body.monospacedDigit()).foregroundStyle(palette.secondary)
                }.labPadPanel()
            }
            LabPadSectionStatus(section: session.standings)
            let layout = width >= 940 && !typeSize.usesExpandedReadingLayout
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
            layout {
                ForEach(session.sport.conferences, id: \.self) { conference in
                    VStack(alignment: .leading, spacing: 16) {
                        Text(conferenceTitle(conference)).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        if mode == "Division" {
                            ForEach(LabStandingsDivision.groups(session.standings.value ?? [], sport: session.sport, conference: conference)) { group in
                                VStack(alignment: .leading, spacing: 12) {
                                    Text(group.name).font(.headline)
                                    LabPadStandingTable(session: session, rows: group.rows, division: true)
                                }.labPadPanel()
                            }
                        } else {
                            LabPadStandingTable(session: session, rows: (session.standings.value ?? []).filter { $0.conference == conference }.sorted { $0.rank < $1.rank })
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
    var compact = false
    var division = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.hubContentWidth) private var width
    private var palette: LabPadPalette { LabPadPalette() }
    private var stacksRows: Bool { typeSize.usesExpandedReadingLayout || width < 350 || (!compact && width < 455) }
    private var metricTitle: String { session.sport == .nfl ? "PCT" : session.sport.standingsMetric }
    var body: some View {
        VStack(spacing: 0) {
            if rows.isEmpty {
                Text("Standings are unavailable. Pull to refresh.")
                    .font(.callout).foregroundStyle(palette.secondary).padding(.vertical, 12)
            }
            if !rows.isEmpty && !stacksRows {
                HStack(spacing: 8) {
                    Text("TEAM").frame(maxWidth: .infinity, alignment: .leading)
                    Text(session.sport == .nhl ? "W–L–OT" : session.sport == .nfl ? "W–L–T" : "W–L").frame(width: 80)
                    Text(metricTitle).frame(width: 50)
                    if !compact { Text("STRK").frame(width: 44) }
                }.font(.caption.weight(.semibold)).foregroundStyle(palette.secondary).padding(.vertical, 12)
            }
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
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
                                Text(session.sport.record(row)).frame(width: 80)
                                Text(metric(row)).foregroundStyle(palette.secondary).frame(width: 50)
                                if !compact { Text(row.streak).foregroundStyle(row.streak.hasPrefix("W") ? palette.accent : palette.secondary).frame(width: 44) }
                            }.font(.subheadline.monospacedDigit())
                        }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 9)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(row.id == session.team.id ? palette.accent.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 7))
                }
                .accessibilityIdentifier("\(session.sport.key).pad.standing.\(row.id)")
                Divider().overlay(palette.line)
            }
        }
    }
    private func teamName(_ row: NBAStanding, rank: Int) -> some View {
        HStack(spacing: 8) {
            Text("\(rank)").font(.caption.monospacedDigit()).foregroundStyle(palette.secondary).frame(minWidth: 18)
            if let team = session.sport.team(row.id) {
                Image(team.logoAssetName).resizable().scaledToFit().frame(width: 21, height: 21).accessibilityHidden(true)
            }
            Text(compact ? session.sport.team(row.id)?.name ?? row.id : session.sport.team(row.id)?.fullName ?? row.id)
                .fontWeight(row.id == session.team.id ? .semibold : .regular)
                .foregroundStyle(row.id == session.team.id ? palette.accent : palette.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    private func metric(_ row: NBAStanding) -> String {
        if session.sport == .nfl { return row.pct }
        if division, session.sport != .nhl, let leader = rows.first { return row.gamesBehindDivisionLeader(leader) }
        return session.sport.metric(row)
    }
}
