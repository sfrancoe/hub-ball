import SwiftUI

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
    private var palette: LabPadPalette { LabPadPalette() }
    private var metricTitle: String { session.sport == .nfl ? "PCT" : session.sport.standingsMetric }
    var body: some View {
        VStack(spacing: 0) {
            if rows.isEmpty {
                Text("Standings are unavailable. Pull to refresh.")
                    .font(.callout).foregroundStyle(palette.secondary).padding(.vertical, 12)
            }
            if !typeSize.usesExpandedReadingLayout {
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
                        if typeSize.usesExpandedReadingLayout {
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
                    .padding(.horizontal, 8).padding(.vertical, 13)
                    .frame(maxWidth: .infinity, minHeight: 48)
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
            Text(compact ? session.sport.team(row.id)?.placeName ?? row.id : session.sport.team(row.id)?.fullName ?? row.id)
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
