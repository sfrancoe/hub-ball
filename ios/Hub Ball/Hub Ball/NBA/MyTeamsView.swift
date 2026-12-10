import SwiftUI

struct MyTeamsView: View {
    let store: MyTeamsStore
    let onSelectTeam: (NBATeam) -> Void
    @AppStorage("lab.favoriteTeams") private var favorites = ""
    @AppStorage("lab.sport") private var activeSportRaw = "NBA"
    @State private var showingPicker = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var subscriptions: HubBallSubscriptionStore { .shared }

    private var subtitleText: String {
        let count = store.orderedTeams.count
        let teamWord = count == 1 ? "team" : "teams"
        if store.liveCount > 0 {
            return "\(count) \(teamWord) · \(store.liveCount) live now"
        }
        if store.todayCount > 0 {
            let gameWord = store.todayCount == 1 ? "game" : "games"
            return "\(count) \(teamWord) · \(store.todayCount) \(gameWord) today"
        }
        return "\(count) \(teamWord) across your leagues"
    }

    var body: some View {
        GeometryReader { geo in
            let columnsCount = geo.size.width >= 1060 ? 3 : (geo.size.width >= 580 ? 2 : 1)
            let columns = Array(repeating: GridItem(.flexible(), spacing: HubBallTheme.gridSpacing, alignment: .top), count: columnsCount)

            ScrollView {
                VStack(alignment: .leading, spacing: HubBallTheme.gridSpacing) {
                    header
                    LazyVGrid(columns: columns, alignment: .leading, spacing: HubBallTheme.gridSpacing) {
                        ForEach(store.displayedTeams, id: \.logoAssetName) { team in
                            MyTeamCard(
                                team: team,
                                session: store.session(for: team),
                                onTap: { onSelectTeam(team) }
                            )
                        }
                    }
                    if !subscriptions.isPro {
                        HubBallProGateView(
                            icon: "star.fill",
                            title: "Follow Unlimited Teams Across All 4 Leagues",
                            subtitle: "Free includes 1 team with Home Screen Widgets & Live Activities. Upgrade to Hub Ball Pro to track MLB, NHL, NBA, and NFL together.",
                            compact: true
                        )
                    }
                    if let updated = store.lastUpdated {
                        Text("Updated \(updated.formatted(date: .omitted, time: .shortened))")
                            .font(.caption2)
                            .foregroundStyle(HubBallTheme.textTertiary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .padding(.top, 2)
                    }
                }
                .padding(.horizontal, columnsCount > 1 ? 24 : 14)
                .padding(.vertical, 14)
                .frame(maxWidth: 1380)
                .frame(maxWidth: .infinity)
            }
            .refreshable { await store.refreshAll(force: true) }
            .accessibilityIdentifier("hub.myTeams.scroll")
        }
        .onAppear {
            store.sync(favoritesRaw: favorites, isPro: subscriptions.isPro)
        }
        .task(id: "\(favorites)|\(activeSportRaw)|\(subscriptions.isPro)") {
            store.sync(favoritesRaw: favorites, isPro: subscriptions.isPro)
            await store.refreshAll(force: false)
        }
        .sheet(isPresented: $showingPicker) {
            MyTeamsPickerSheet()
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("My Teams")
                        .font(.title2.bold())
                        .foregroundStyle(HubBallTheme.textPrimary)
                    if store.liveCount > 0 {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(HubBallTheme.winText)
                                .frame(width: 7, height: 7)
                            Text("LIVE")
                                .font(.caption2.weight(.heavy))
                                .foregroundStyle(HubBallTheme.winText)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(HubBallTheme.winBackground, in: Capsule())
                        .overlay(Capsule().strokeBorder(HubBallTheme.winBorder, lineWidth: 1))
                    }
                }
                Text(subtitleText)
                    .font(.subheadline)
                    .foregroundStyle(HubBallTheme.textSecondary)
            }
            Spacer()
            Button {
                showingPicker = true
            } label: {
                Label("Manage", systemImage: "star.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(HubBallTheme.accentBlue)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(HubBallTheme.elevatedSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(HubBallTheme.cardBorder, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("hub.myTeams.manage")
        }
    }
}

private struct MyTeamCard: View {
    let team: NBATeam
    let session: NBASession?
    let onTap: () -> Void
    @State private var liveActivityPinned = false

    private var standing: NBAStanding? { session?.standing }
    private var nextGame: NBAGame? { session?.homeUpcomingGames(limit: 1).first }
    private var isLive: Bool {
        guard let nextGame, let session else { return false }
        return nextGame.isLive && session.homeGameIsFresh(nextGame)
    }
    private var recentFinals: [NBAGame] { Array((session?.homeFinalGames ?? []).suffix(5)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: onTap) {
                VStack(alignment: .leading, spacing: 12) {
                    // Header: Crest + Team Name + League Badge + Record/Rank
                    HStack(spacing: 12) {
                        LabTeamLogo(teamID: team.id, size: 42, sport: team.sport)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(team.fullName)
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(HubBallTheme.textPrimary)
                                    .lineLimit(1)
                                Text(team.sport.rawValue)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(HubBallTheme.textSecondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.white.opacity(0.08), in: Capsule())
                            }
                            if let standing {
                                let rec = team.sport.record(standing, omitZeroTies: true)
                                let streak = standing.streak.isEmpty ? "" : " · \(standing.streak)"
                                Text("\(rec) · #\(standing.rank) \(team.conference)\(streak)")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(HubBallTheme.textSecondary)
                                    .lineLimit(1)
                            } else if session?.standings.loading == true {
                                Text("Loading record…")
                                    .font(.caption)
                                    .foregroundStyle(HubBallTheme.textTertiary)
                            } else {
                                Text(team.division ?? team.conference)
                                    .font(.caption)
                                    .foregroundStyle(HubBallTheme.textTertiary)
                            }
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(HubBallTheme.textTertiary)
                    }

                    // Featured Game Banner (Live or Next Game)
                    gameBanner

                    // Bottom Strip: Last Result + 5-Game Form Pills
                    if !recentFinals.isEmpty {
                        HStack(spacing: 8) {
                            if let last = recentFinals.last {
                                lastResultBadge(last)
                            }
                            Spacer(minLength: 4)
                            HStack(spacing: 4) {
                                ForEach(recentFinals) { game in
                                    let myPts = (game.home.teamID == team.id ? game.home.score : game.away.score) ?? 0
                                    let oppPts = game.opponent(team.id).score ?? 0
                                    let won = myPts > oppPts
                                    Text(won ? "W" : "L")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(won ? HubBallTheme.winText : HubBallTheme.lossText)
                                        .frame(width: 20, height: 20)
                                        .background(won ? HubBallTheme.winBackground : HubBallTheme.lossBackground, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(won ? HubBallTheme.winBorder : HubBallTheme.lossBorder, lineWidth: 0.75))
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("hub.myTeams.card.\(team.sport.key).\(team.id)")

            #if canImport(ActivityKit)
            if isLive, let game = nextGame, HubBallLiveActivityManager.shared.canStartLiveActivities {
                Button {
                    Task {
                        if liveActivityPinned {
                            await HubBallLiveActivityManager.shared.end(gameID: game.id)
                            liveActivityPinned = false
                        } else {
                            liveActivityPinned = await HubBallLiveActivityManager.shared.startOrUpdate(game: game, sport: team.sport)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: liveActivityPinned ? "pin.fill" : "pin")
                            .font(.caption2.weight(.bold))
                        Text(liveActivityPinned ? "Pinned to Lock Screen" : "Pin Live Score to Lock Screen")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Text(liveActivityPinned ? "Stop" : "Live Activity")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(HubBallTheme.textTertiary)
                    }
                    .foregroundStyle(liveActivityPinned ? HubBallTheme.winText : HubBallTheme.accentBlue)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
                .onAppear {
                    liveActivityPinned = HubBallLiveActivityManager.shared.hasActiveActivity(for: game.id)
                }
            }
            #endif
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                RadialGradient(
                    colors: [team.primaryGlow.opacity(0.24), .clear],
                    center: .topLeading,
                    startRadius: 8,
                    endRadius: 260
                )
                RadialGradient(
                    colors: [team.secondaryGlow.opacity(0.16), .clear],
                    center: .bottomTrailing,
                    startRadius: 8,
                    endRadius: 220
                )
            }
        }
        .hubBallGlassCard(cornerRadius: 16)
    }

    @ViewBuilder
    private var gameBanner: some View {
        if let game = nextGame {
            let opp = game.opponent(team.id)
            let isHome = game.home.teamID == team.id
            let mySide = isHome ? game.home : game.away
            let isToday = Calendar.current.isDateInToday(game.date)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if isLive {
                        HStack(spacing: 4) {
                            Circle().fill(HubBallTheme.winText).frame(width: 6, height: 6)
                            Text("LIVE")
                                .font(.caption2.weight(.heavy))
                                .foregroundStyle(HubBallTheme.winText)
                        }
                        if !game.status.isEmpty {
                            Text("· \(game.status)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(HubBallTheme.textPrimary)
                        }
                    } else {
                        let datePrefix = isToday
                            ? "TODAY"
                            : game.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()).uppercased()
                        let timeText = game.date.formatted(date: .omitted, time: .shortened)
                        Text("\(datePrefix) · \(timeText)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(isToday ? HubBallTheme.accentBlue : HubBallTheme.textTertiary)
                    }
                    Spacer()
                    if !game.broadcast.isEmpty {
                        Text(game.broadcast)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(HubBallTheme.textSecondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.07), in: Capsule())
                    }
                }

                HStack(spacing: 10) {
                    Text(isHome ? "vs" : "@")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(HubBallTheme.textTertiary)
                    LabTeamLogo(teamID: opp.teamID, size: 24, sport: team.sport)
                    Text(opp.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HubBallTheme.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    if isLive, let myScore = mySide.score, let oppScore = opp.score {
                        Text("\(myScore)–\(oppScore)")
                            .font(.headline.weight(.bold).monospacedDigit())
                            .foregroundStyle(HubBallTheme.textPrimary)
                    } else {
                        Text(isHome ? "Home" : "Away")
                            .font(.caption)
                            .foregroundStyle(HubBallTheme.textTertiary)
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(Color.white.opacity(isLive ? 0.09 : 0.05), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(isLive ? HubBallTheme.winBorder : HubBallTheme.subtleDivider, lineWidth: 1)
            }
        } else if session?.schedule.loading == true {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading schedule…")
                    .font(.caption)
                    .foregroundStyle(HubBallTheme.textTertiary)
            }
            .padding(.vertical, 6)
        } else {
            Text("No upcoming games scheduled")
                .font(.caption)
                .foregroundStyle(HubBallTheme.textTertiary)
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func lastResultBadge(_ game: NBAGame) -> some View {
        let isHome = game.home.teamID == team.id
        let myPts = (isHome ? game.home.score : game.away.score) ?? 0
        let opp = game.opponent(team.id)
        let oppPts = opp.score ?? 0
        let won = myPts > oppPts
        return HStack(spacing: 4) {
            Text(won ? "Won" : "Lost")
                .font(.caption2.weight(.bold))
                .foregroundStyle(won ? HubBallTheme.winText : Color(hubHex: "#FCA5A5"))
            Text("\(myPts)–\(oppPts)")
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(HubBallTheme.textPrimary)
            Text("\(isHome ? "vs" : "@") \(opp.abbreviation)")
                .font(.caption2)
                .foregroundStyle(HubBallTheme.textSecondary)
        }
        .lineLimit(1)
    }
}

struct MyTeamsPickerSheet: View {
    @State private var sport = LabSport.mlb
    @State private var search = ""
    @State private var showingPaywall = false
    @AppStorage("lab.favoriteTeams") private var favorites = ""
    @AppStorage("lab.sport") private var activeSportRaw = "NBA"
    @AppStorage("lab.nba.team") private var nbaTeamID = "2"
    @AppStorage("lab.nfl.team") private var nflTeamID = "17"
    @AppStorage("lab.nhl.team") private var nhlTeamID = "1"
    @AppStorage("lab.mlb.team") private var mlbTeamID = ""
    @Environment(\.dismiss) private var dismiss
    private var subscriptions: HubBallSubscriptionStore { .shared }

    private var activeFreeKey: String {
        let activeSport = LabSport(rawValue: activeSportRaw) ?? .nba
        let id: String = switch activeSport {
        case .nba: nbaTeamID
        case .nfl: nflTeamID
        case .nhl: nhlTeamID
        case .mlb: mlbTeamID.isEmpty ? LabSport.mlb.defaultTeamID : mlbTeamID
        }
        return "\(activeSport.key):\(id)"
    }

    private var filtered: [NBATeam] {
        let all = LabFavorites.sorted(sport.teams, stored: favorites)
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.fullName.localizedCaseInsensitiveContains(q)
                || $0.abbreviation.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !subscriptions.isPro {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(HubBallTheme.accentBlue)
                        Text("Free includes 1 team across all 4 leagues. Upgrade to Pro to follow multiple teams.")
                            .font(.caption)
                            .foregroundStyle(HubBallTheme.textSecondary)
                        Spacer()
                        Button("Upgrade") { showingPaywall = true }
                            .font(.caption.weight(.bold))
                            .foregroundStyle(HubBallTheme.accentBlue)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(HubBallTheme.elevatedSurface)
                }

                Picker("League", selection: $sport) {
                    ForEach(LabSport.leagueBarOrder, id: \.self) { league in
                        Text(league.rawValue).tag(league)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                List {
                    ForEach(filtered) { team in
                        let saved = subscriptions.isPro
                            ? LabFavorites.contains(team, stored: favorites)
                            : LabFavorites.key(team) == activeFreeKey
                        Button {
                            if subscriptions.isPro {
                                favorites = LabFavorites.toggled(team, stored: favorites)
                            } else if !saved {
                                showingPaywall = true
                            }
                        } label: {
                            HStack(spacing: 12) {
                                LabTeamLogo(teamID: team.id, size: 34, sport: sport)
                                Text(team.fullName)
                                    .foregroundStyle(HubBallTheme.textPrimary)
                                Spacer()
                                if subscriptions.isPro || saved {
                                    Image(systemName: saved ? "star.fill" : "star")
                                        .foregroundStyle(saved ? HubBallTheme.accentBlue : HubBallTheme.textTertiary)
                                } else {
                                    Image(systemName: "lock.fill")
                                        .font(.caption)
                                        .foregroundStyle(HubBallTheme.textTertiary)
                                }
                            }
                            .frame(minHeight: 42)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .background(HubBallTheme.canvasBackground)
            .searchable(text: $search, prompt: "Search \(sport.rawValue) teams")
            .navigationTitle("Manage My Teams")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showingPaywall) { HubBallPaywallView() }
        }
        .tint(HubBallTheme.accentBlue)
        .preferredColorScheme(.dark)
        .onAppear {
            if !subscriptions.isPro, let active = LabSport(rawValue: activeSportRaw) {
                sport = active
            }
        }
    }
}
