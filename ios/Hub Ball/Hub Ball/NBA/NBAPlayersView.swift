import SwiftUI

struct NBAPlayerSortHeader: View {
    let title: String
    let label: String
    let selected: Bool
    let ascending: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 1) {
                Text(title)
                if selected { Image(systemName: ascending ? "arrow.up" : "arrow.down").font(.system(size: 8, weight: .bold)) }
            }
            .font(.caption2.weight(.bold))
            .foregroundStyle(selected ? AppColor.amber : AppColor.boneDim)
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(selected ? (ascending ? "Ascending" : "Descending") : "Not sorted")
    }
}

struct NBACareerView: View {
    let player: BDLPlayer
    let provider: BDLPlayers
    @Environment(\.dismiss) private var dismiss
    @State private var phase = BDLCareerPhase.regular

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(player.name).font(AppFont.displayLarge).lineLimit(1).minimumScaleFactor(0.7)
                        Text("Per game").font(.caption2).foregroundStyle(AppColor.boneMuted)
                    }
                    Picker("Season type", selection: $phase) {
                        ForEach(BDLCareerPhase.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("nba.players.phase")
                    NBACareerContent(player: player, phase: phase, provider: provider)
                        .id(phase)
                    Text("Completed games reported by BALLDONTLIE. Historical coverage varies. A dash means unavailable or no shooting attempts.")
                        .font(.caption2).foregroundStyle(AppColor.boneDim)
                }
                .padding(16)
                .frame(maxWidth: 900).frame(maxWidth: .infinity)
            }
            .background(AppColor.night)
            .foregroundStyle(AppColor.bone)
            .navigationTitle("Player profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(AppColor.amber)
        .preferredColorScheme(.dark)
    }
}

private struct NBACareerContent: View {
    let player: BDLPlayer
    let phase: BDLCareerPhase
    let provider: BDLPlayers
    @State private var snapshot: BDLCareerSnapshot?
    @State private var recentSeasons: BDLCareerSnapshot?
    @State private var loading = true
    @State private var gamesLoaded = 0
    @State private var error: String?
    @State private var request = 0
    @State private var force = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            content(at: timeline.date)
        }
        .onAppear { LabPilotMeasurements.begin("career", key: "\(player.id)-\(phase.rawValue)") }
        .onChange(of: !loading && snapshot != nil) { _, ready in
            if ready {
                LabPilotMeasurements.mark("career.contentObserved", scope: "career", key: "\(player.id)-\(phase.rawValue)", finish: true)
                if phase == .regular { LabPilotMeasurements.mark("profile.completeCareerObserved", scope: "profile", key: "bdl-\(player.id)", finish: true) }
            }
        }
        .task(id: request) {
            if await CareerHistoryRefresh.run(force: force, load: load) {
                error = "Stats temporarily unavailable. Tap Retry to check again."
            }
        }
    }

    private func content(at now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if loading {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(snapshot == nil ? "Loading career history…" : "Checking recent seasons…")
                        .font(.subheadline)
                    if snapshot == nil {
                        Text(gamesLoaded > 0 ? "\(gamesLoaded.formatted()) games loaded. You can leave and return while progress is saved." :
                                "Recent seasons appear first. Career totals appear when history is complete.")
                            .font(.caption).foregroundStyle(AppColor.boneDim)
                    }
                }
                .accessibilityIdentifier("nba.players.careerLoading")
            }
            if let display = snapshot ?? recentSeasons, display.validity?.isUsable(at: now) != false, display.seasons.values.contains(where: { $0.games > 0 }) {
                if snapshot == nil {
                    Text(loading ? "Recent seasons · career history loading" : "Recent seasons · history incomplete")
                        .font(.caption.weight(.semibold)).foregroundStyle(AppColor.amber)
                        .accessibilityIdentifier("nba.players.recentSeasons")
                    if display.seasons.values.contains(where: \.isAverageOnly) {
                        Text("Saved season averages. Exact totals are still loading.")
                            .font(.caption2).foregroundStyle(AppColor.boneDim)
                    }
                }
                NBACareerTable(snapshot: display, showCareer: snapshot != nil)
                    .accessibilityIdentifier("nba.players.career.\(phase.rawValue)")
                Text("Swipe for more stats").font(.caption2).foregroundStyle(AppColor.boneMuted)
                    .accessibilityCustomContent(AccessibilityCustomContentKey("Data freshness"), display.validity?.message(at: now).map { Text(verbatim: $0) })
                Button("Refresh") { force = true; request += 1 }
                    .font(.caption).foregroundStyle(AppColor.amber)
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .trailing)
                    .disabled(loading)
            } else if !loading, error == nil, (snapshot ?? recentSeasons)?.validity?.isUsable(at: now) != false {
                Text("No \(phase.title.lowercased()) stats reported for this player.")
                    .font(.subheadline).foregroundStyle(AppColor.boneDim)
            }
            if (snapshot ?? recentSeasons)?.validity?.sport == nil, let message = (snapshot ?? recentSeasons)?.validity?.message(at: now) {
                Label(message, systemImage: "clock").font(.caption).foregroundStyle(AppColor.amber)
                    .accessibilityIdentifier("nba.players.validity")
                if snapshot?.validity?.isUsable(at: now) == false {
                    Button("Refresh") { force = true; request += 1 }.disabled(loading)
                }
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.subheadline).foregroundStyle(AppColor.amber)
                Button("Retry") { force = false; request += 1 }.foregroundStyle(AppColor.amber)
            }
        }
    }

    private func load(force: Bool) async -> Bool {
        loading = true
        gamesLoaded = 0
        error = nil
        let saved: BDLCareerSnapshot?
        if let snapshot, snapshot.validity?.isUsable(at: .now) != false { saved = snapshot }
        else { saved = await provider.saved(player.id, phase: phase) }
        guard !Task.isCancelled else { return false }
        snapshot = saved
        if !force, request == 0, let saved, saved.validity?.isFresh(at: .now) != false, saved.latestCheckedSeason == BDLParse.season(),
           Date().timeIntervalSince(saved.updated) < 86400 {
            loading = false
            return false
        }
        do {
            let result = try await provider.career(player.id, phase: phase, saved: saved, force: force) { update in
                await MainActor.run {
                    gamesLoaded = update.gamesLoaded
                    recentSeasons = update.recentSeasons
                }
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
            guard !Task.isCancelled else { return false }
            let message = CareerHistoryRefresh.failureMessage(error)
            self.error = message + (snapshot == nil ? "" : " Showing the last saved update.")
        }
        loading = false
        return false
    }
}

private struct NBACareerTable: View {
    let snapshot: BDLCareerSnapshot
    var showCareer = true
    @State private var sort = "season"
    @State private var ascending = false
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight = LabStatTableStyle.rowHeight
    @ScaledMetric(relativeTo: .subheadline) private var playerFontSize = LabStatTableStyle.fontSize
    @ScaledMetric(relativeTo: .caption) private var columnWidth = LabStatTableStyle.columnWidth
    @ScaledMetric(relativeTo: .caption) private var headerHeight = LabStatTableStyle.headerHeight
    @Environment(\.dynamicTypeSize) private var typeSize

    private struct Row: Identifiable {
        let id: Int
        let title: String
        let line: BDLCareerLine
        var career: Bool { id <= 0 }
        var total: Bool { id == -1 }
    }

    var body: some View {
        let career = showCareer ? [Row(id: 0, title: "Career", line: snapshot.total)] : []
        let totals = showCareer ? [Row(id: -1, title: "Total", line: snapshot.total)] : []
        let rows = career + BDLPlayerTable.seasons(snapshot, sort: sort, ascending: ascending, perGame: true).map { year in
            Row(id: year, title: String(year), line: snapshot.seasons[year]!)
        } + totals
        GeometryReader { geometry in
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) {
                    sortHeader("season", title: "YEAR", label: "Year")
                        .frame(height: headerHeight)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 8)
                    ForEach(rows) { row in
                        let teams = row.line.teams.sorted().joined(separator: "/")
                        Group {
                            if typeSize.isAccessibilitySize {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(row.title).fontWeight(.semibold)
                                    if !row.career, !teams.isEmpty {
                                        Text(teams).font(.system(size: playerFontSize * 0.6)).foregroundStyle(AppColor.boneMuted)
                                    }
                                }
                            } else {
                                Text("\(Text(row.title).fontWeight(.semibold))\(Text(row.career || teams.isEmpty ? "" : " " + teams).foregroundStyle(AppColor.boneMuted))")
                            }
                        }
                            .font(.system(size: playerFontSize))
                            .lineLimit(1).minimumScaleFactor(0.6).allowsTightening(true)
                            .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: rowHeight, maxHeight: rowHeight, alignment: .leading)
                        .modifier(NBACareerRowStyle(career: row.career))
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("nba.players.season.\(row.id)")
                    }
                }
                .frame(width: min(geometry.size.width * 0.25, 125))
                .overlay(alignment: .trailing) { Rectangle().fill(AppColor.rule).frame(width: 1) }
                ScrollView(.horizontal) {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            ForEach(BDLCareerStat.allCases) { stat in
                                sortHeader(stat.rawValue, title: stat.abbreviation, label: stat.label)
                                    .frame(width: columnWidth, height: headerHeight)
                            }
                        }
                        ForEach(rows) { row in
                            HStack(spacing: 0) {
                                ForEach(BDLCareerStat.allCases) { stat in
                                    let text = BDLPlayerTable.display(stat, line: row.line, perGame: !row.total)
                                    Text(text).font(.system(size: playerFontSize).monospacedDigit())
                                        .lineLimit(1).minimumScaleFactor(0.65)
                                        .foregroundStyle(row.career ? AppColor.amber : AppColor.boneDim)
                                        .frame(width: columnWidth, height: rowHeight)
                                        .accessibilityLabel("\(row.title), \(stat.label), \(text)")
                                        .accessibilityIdentifier("nba.players.stat.\(row.id).\(stat.rawValue)")
                                }
                            }.modifier(NBACareerRowStyle(career: row.career))
                        }
                    }.padding(.bottom, 5)
                }
                .accessibilityIdentifier("nba.players.statsTable")
            }
        }
        .frame(height: headerHeight + rowHeight * CGFloat(rows.count) + 5)
    }

    private func sortHeader(_ key: String, title: String, label: String) -> some View {
        NBAPlayerSortHeader(title: title, label: label, selected: sort == key, ascending: ascending) {
            if sort == key { ascending.toggle() }
            else { sort = key; ascending = false }
        }
        .accessibilityIdentifier("nba.players.careerColumn.\(key)")
    }

}

struct NBACareerRowStyle: ViewModifier {
    let career: Bool
    func body(content: Content) -> some View {
        content
            .background(career ? AppColor.amber.opacity(0.10) : AppColor.nightRaised)
            .overlay(alignment: .bottom) { Rectangle().fill(AppColor.rule).frame(height: 0.5) }
    }
}
