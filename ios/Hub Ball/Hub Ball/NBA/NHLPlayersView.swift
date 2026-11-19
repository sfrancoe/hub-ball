import SwiftUI

struct NHLPlayerGroupPicker: View {
    @Binding var group: NHLPlayerGroup
    var body: some View {
        HStack(spacing: 2) {
            ForEach(NHLPlayerGroup.allCases) { value in
                Button { group = value } label: {
                    Text(value.rawValue).font(.caption2.weight(.semibold))
                        .lineLimit(1).minimumScaleFactor(0.65)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .padding(.horizontal, 2)
                        .background(group == value ? AppColor.boneMuted.opacity(0.45) : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(value.rawValue)
                .accessibilityAddTraits(group == value ? .isSelected : [])
            }
        }
        .padding(3).background(AppColor.boneMuted.opacity(0.18), in: Capsule())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

/// Uses the NBA Players metrics, typography, sort headers and row backgrounds.
/// Both sides use the same ordered rows, so horizontal scrolling cannot detach names.
private struct NHLPlayerStatsTable: View {
    struct Row: Identifiable {
        let id: Int
        let name: String
        let title: String
        var detail = ""
        let line: NHLSeasonLine?
    }
    let rows: [Row]
    let group: NHLPlayerGroup
    let career: Bool
    var total: NHLSeasonLine?
    var open: ((Int) -> Void)?
    @State private var sort: String
    @State private var ascending = false
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight = LabStatTableStyle.rowHeight
    @ScaledMetric(relativeTo: .subheadline) private var fontSize = LabStatTableStyle.fontSize
    @ScaledMetric(relativeTo: .caption) private var columnWidth = LabStatTableStyle.columnWidth
    @ScaledMetric(relativeTo: .caption) private var headerHeight = LabStatTableStyle.headerHeight

    init(rows: [Row], group: NHLPlayerGroup, career: Bool, total: NHLSeasonLine? = nil, open: ((Int) -> Void)? = nil) {
        self.rows = rows; self.group = group; self.career = career; self.total = total; self.open = open
        _sort = State(initialValue: career ? "season" : group.columns[1].rawValue)
    }
    var body: some View {
        let sorted = NHLPlayerTable.ordered(rows, sort: sort, ascending: ascending, name: { $0.name }, id: { $0.id }, line: { $0.line })
        let display = sorted + (total.map { [Row(id: -1, name: "Career total", title: "Total", line: $0)] } ?? [])
        GeometryReader { geometry in
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) {
                    sortHeader(career ? "season" : "name", title: career ? "YEAR" : "PLAYER", label: career ? "Year" : "Player name")
                        .frame(height: headerHeight)
                    ForEach(display) { row in
                        Group {
                            if let open {
                                Button { open(row.id) } label: { name(row) }
                                    .buttonStyle(.plain).accessibilityLabel(row.name + ", " + row.detail)
                                    .accessibilityHint("Open player profile and career stats")
                            } else { name(row).accessibilityLabel(row.name) }
                        }
                        .accessibilityIdentifier("nhl.players.\(career ? "season" : "result").\(row.id)")
                        .modifier(NBACareerRowStyle(career: row.id == -1))
                    }.id("\(sort):\(ascending)")
                }
                .frame(width: min(geometry.size.width * (career ? 0.25 : 0.38), career ? 125 : 185))
                .overlay(alignment: .trailing) { Rectangle().fill(AppColor.rule).frame(width: 1) }
                ScrollView(.horizontal) {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            ForEach(group.columns) { stat in
                                sortHeader(stat.rawValue, title: stat.title, label: stat.label).frame(width: columnWidth, height: headerHeight)
                            }
                        }
                        ForEach(display) { row in
                            HStack(spacing: 0) {
                                ForEach(group.columns) { stat in
                                    let text = row.line?.display(stat) ?? "—"
                                    Text(text).font(.system(size: fontSize).monospacedDigit())
                                        .lineLimit(1).minimumScaleFactor(0.65)
                                        .foregroundStyle(row.id == -1 ? AppColor.amber : sort == stat.rawValue ? AppColor.bone : AppColor.boneDim)
                                        .frame(width: columnWidth, height: rowHeight)
                                        .accessibilityLabel("\(row.name), \(stat.label), \(text)")
                                        .accessibilityIdentifier("nhl.players.\(career ? "stat" : "rosterStat").\(row.id).\(stat.rawValue)")
                                }
                            }.modifier(NBACareerRowStyle(career: row.id == -1))
                        }.id("\(sort):\(ascending)")
                    }.padding(.bottom, 5)
                }.accessibilityIdentifier("nhl.players.\(career ? "statsTable" : "rosterStatsTable")")
            }
        }
        .frame(height: headerHeight + rowHeight * CGFloat(display.count) + 5)
    }
    private func name(_ row: Row) -> some View {
        Text("\(Text(row.title).foregroundStyle(AppColor.bone))\(Text(row.detail.isEmpty ? "" : " · " + row.detail).foregroundStyle(AppColor.boneMuted))")
            .font(.system(size: fontSize)).lineLimit(1).minimumScaleFactor(0.6).allowsTightening(true)
            .padding(.horizontal, 5)
            .frame(maxWidth: .infinity, minHeight: rowHeight, maxHeight: rowHeight, alignment: .leading)
            .contentShape(Rectangle())
    }
    private func sortHeader(_ key: String, title: String, label: String) -> some View {
        NBAPlayerSortHeader(title: title, label: label, selected: sort == key, ascending: ascending) {
            if sort == key { ascending.toggle() } else { sort = key; ascending = key == "name" }
        }.accessibilityIdentifier("nhl.players.\(career ? "careerColumn" : "rosterColumn").\(key)")
    }
}

struct NHLPlayerProfile: View {
    let player: NHLPlayer
    let team: NBATeam?
    let provider: NHLPlayers
    @Environment(\.dismiss) private var dismiss
    @State private var phase = BDLCareerPhase.regular
    @State private var group: NHLPlayerGroup
    init(player: NHLPlayer, team: NBATeam?, provider: NHLPlayers) {
        self.player = player; self.team = team; self.provider = provider
        _group = State(initialValue: NHLPlayerGroup.initial(position: player.position))
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(player.name).font(AppFont.displayLarge).lineLimit(1).minimumScaleFactor(0.7)
                    Text(([player.jersey.isEmpty ? "" : "#" + player.jersey, player.position, team?.fullName ?? ""].filter { !$0.isEmpty }).joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(AppColor.boneMuted)
                    if !player.biography.isEmpty {
                        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 8) {
                            ForEach(player.biography, id: \.0) { label, value in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(label).font(.caption2).foregroundStyle(AppColor.boneMuted)
                                    Text(value).font(.subheadline)
                                }
                                .accessibilityElement(children: .combine)
                                .accessibilityIdentifier("nhl.players.bio.\(label)")
                            }
                        }.padding(10).background(AppColor.nightRaised)
                    }
                    Picker("Season type", selection: $phase) {
                        ForEach(BDLCareerPhase.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented).accessibilityIdentifier("nhl.players.phase")
                    NHLPlayerGroupPicker(group: $group)
                    NHLCareerContent(player: player, phase: phase, group: group, provider: provider).id(phase)
                    Text("Season totals across all teams, for seasons reported by BALLDONTLIE. A dash means unavailable. Career faceoff percentage and skater ice time are not estimated from rounded rates.")
                        .font(.caption2).foregroundStyle(AppColor.boneDim)
                }.padding(16).frame(maxWidth: 900).frame(maxWidth: .infinity)
            }
            .background(AppColor.night).foregroundStyle(AppColor.bone)
            .navigationTitle("Player profile").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }.tint(AppColor.amber).preferredColorScheme(.dark)
    }
}

private struct NHLCareerContent: View {
    let player: NHLPlayer
    let phase: BDLCareerPhase
    let group: NHLPlayerGroup
    let provider: NHLPlayers
    @State private var snapshot: NHLCareerSnapshot?
    @State private var recent: NHLCareerSnapshot?
    @State private var loading = true
    @State private var error: String?
    @State private var sourceConflict = false
    @State private var request = 0
    @State private var force = false
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in content(at: timeline.date) }
            .task(id: request) {
                if await CareerHistoryRefresh.run(force: force, load: load) {
                    error = "Stats temporarily unavailable. Tap Retry to check again."
                }
            }
    }
    private func content(at now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if loading {
                ProgressView(snapshot == nil ? "Loading career history…" : "Checking recent seasons…").font(.subheadline)
                    .accessibilityIdentifier("nhl.players.careerLoading")
            }
            if let display = snapshot ?? recent, display.validity?.isUsable(at: now) != false, !display.seasons.isEmpty {
                if snapshot == nil {
                    Text(loading ? "Recent seasons · career history loading" : "Recent seasons · history incomplete")
                        .font(.caption).foregroundStyle(AppColor.amber)
                        .accessibilityIdentifier("nhl.players.recentSeasons")
                }
                NHLPlayerStatsTable(rows: display.seasons.map { .init(id: $0.key, name: String($0.key), title: String($0.key), line: $0.value) },
                                    group: group, career: true, total: snapshot?.total).id(group)
                Text("Swipe for more stats").font(.caption2).foregroundStyle(AppColor.boneMuted)
            } else if !loading, error == nil, (snapshot ?? recent)?.validity?.isUsable(at: now) != false {
                Text("No \(phase.title.lowercased()) stats reported for this player.").font(.subheadline).foregroundStyle(AppColor.boneDim)
            }
            if !sourceConflict, let message = (snapshot ?? recent)?.validity?.message(at: now) {
                Label(message, systemImage: "clock").font(.caption).foregroundStyle(AppColor.amber)
                    .accessibilityIdentifier("nhl.players.validity")
            }
            if let error {
                let showingSaved = snapshot.map { $0.validity?.isUsable(at: now) != false && !$0.seasons.isEmpty } ?? false
                let savedDate = showingSaved ? snapshot?.updated.formatted(date: .abbreviated, time: .shortened) : nil
                Label(error + (savedDate.map { " Showing the last saved update from \($0)." } ?? ""), systemImage: "exclamationmark.circle").font(.subheadline).foregroundStyle(AppColor.amber)
                    .accessibilityIdentifier(sourceConflict ? "nhl.players.sourceConflict" : "nhl.players.careerError")
                if !sourceConflict {
                    Button("Retry") { force = false; request += 1 }.foregroundStyle(AppColor.amber)
                }
            }
            if snapshot != nil, !sourceConflict {
                Button("Refresh") { force = true; request += 1 }.font(.caption).foregroundStyle(AppColor.amber)
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .trailing).disabled(loading)
            }
        }
    }
    private func load(force: Bool) async -> Bool {
        loading = true; error = nil; sourceConflict = false
        if snapshot == nil { snapshot = await provider.saved(player.id, phase: phase) }
        guard !Task.isCancelled else { return false }
        if !force, request == 0, let snapshot, snapshot.validity?.isFresh(at: .now) != false, snapshot.latestCheckedSeason == BDLNHLParse.season(),
           (0..<86400).contains(Date().timeIntervalSince(snapshot.updated)) { loading = false; return false }
        do {
            let result = try await provider.career(player.id, phase: phase, force: force) { update in
                await MainActor.run { recent = update }
            }
            guard !Task.isCancelled else { return false }
            snapshot = result
            loading = false
            return result.validity?.historyRefreshPending == true
        } catch is CareerHistoryPending {
            guard !Task.isCancelled else { return false }
            self.error = "Updating career history…"
            loading = false
            return true
        } catch {
            guard !Task.isCancelled, !APIError.isCancellation(error) else { return false }
            sourceConflict = (error as? LabStatsError)?.isSourceConflict == true
            self.error = ((error as? BDLError)?.errorDescription ?? (error as? LabStatsError)?.errorDescription ?? "Career stats are unavailable. Please retry.")
        }
        loading = false
        return false
    }
}
