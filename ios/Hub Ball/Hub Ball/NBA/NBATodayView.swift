import SwiftUI

struct NBATodayView: View {
    let session: NBASession
    let availableHeight: CGFloat
    @Binding var teamID: String
    let open: (NBAGame) -> Void
    let navigate: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showingTeams = false
    @AppStorage("lab.favoriteTeams") private var favorites = ""
    @ScaledMetric(relativeTo: .largeTitle) private var teamHeadingHeight = 44.0
    @ScaledMetric(relativeTo: .subheadline) private var scheduleDateWidth = 128.0
    @ScaledMetric(relativeTo: .subheadline) private var scheduleWeekdayWidth = 34.0
    @ScaledMetric(relativeTo: .subheadline) private var scheduleTimeWidth = 70.0
    @ScaledMetric(relativeTo: .subheadline) private var scheduleLocationWidth = 20.0
    init(session: NBASession, teamID: Binding<String>, availableHeight: CGFloat = 0, open: @escaping (NBAGame) -> Void, navigate: @escaping (String) -> Void) {
        self.session = session; self._teamID = teamID; self.open = open; self.navigate = navigate
        self.availableHeight = availableHeight
    }
    private var standingsGap: some View {
        StandingsGapLine()
            .stroke(AppColor.boneMuted, lineWidth: 1)
            .frame(height: 5)
            .accessibilityHidden(true)
    }
    var body: some View {
        // Anchor the result strip independently of the sections below it. Only the
        // lower gaps share spare height; short screens and larger text scroll.
        VStack(alignment: .leading, spacing: 0) {
            teamHeading
                .frame(height: teamHeadingHeight)
                .padding(.bottom, 26)
            if session.schedule.value?.games.contains(where: \.isFinal) == true {
                recentResults
                if let game = latestGame {
                    VStack(alignment: .leading, spacing: 0) {
                        scheduleRow(game, isResult: true)
                        if supportsLastGameHighlight,
                           let highlight = LabLastGameHighlight.summary(game: game, box: session.box(game.id).value, team: session.team) {
                            latestGameHighlightRow(highlight, game: game)
                        }
                    }
                    .padding(.top, 20)
                    .task(id: supportsLastGameHighlight ? "\(session.team.id):\(game.id)" : "") {
                        guard supportsLastGameHighlight else { return }
                        await session.loadHomeBox(game.id)
                    }
                }
                Spacer(minLength: 14)
            }
            VStack(alignment: .leading, spacing: 8) {
                homeStandings
                NBASectionStatus(section: session.schedule)
                if LabStatsConfiguration.enabled || HubStatsConfiguration.enabled { NBASectionStatus(section: session.scoreboard) }
                NBASectionStatus(section: session.standings)
            }
            Spacer(minLength: 14)
            if !upcomingGames.isEmpty {
                upcomingSchedule
                Spacer(minLength: 14)
            }
            homeLeaders
        }
        .frame(minHeight: availableHeight + (latestGame == nil ? 0 : 12), alignment: .top)
    }

    private var teamHeading: some View {
        HStack(spacing: 9) {
            Image(session.team.logoAssetName)
                .renderingMode(.original)
                .resizable()
                .scaledToFit()
                .frame(width: 44, height: 44)
            .accessibilityHidden(true)
            Button { showingTeams = true } label: {
                HStack(spacing: 8) {
                    Text(session.team.fullName).font(AppFont.displayLarge).foregroundStyle(AppColor.bone).lineLimit(1).minimumScaleFactor(0.65)
                    if !LabStatsConfiguration.enabled { Image(systemName: "chevron.down").font(.subheadline.weight(.bold)) }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(LabStatsConfiguration.enabled)
            .accessibilityLabel("Switch team")
            .accessibilityValue(session.team.fullName)
            .accessibilityCustomContent(AccessibilityCustomContentKey("Schedule freshness"), session.schedule.validityMessage.map { Text(verbatim: $0) })
            .accessibilityCustomContent(AccessibilityCustomContentKey("Score freshness"), session.scoreboard.validityMessage.map { Text(verbatim: $0) })
            .accessibilityCustomContent(AccessibilityCustomContentKey("Standings freshness"), session.standings.validityMessage.map { Text(verbatim: $0) })
            .accessibilityHint("Opens the team menu")
            .accessibilityIdentifier("\(session.sport.key).chooseTeam")
        }
        // Anchor the opened list to the center of the row, not the label's trailing edge.
        .popover(isPresented: $showingTeams, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
            teamMenuContent
                .presentationCompactAdaptation(.popover)
        }
    }

    @ViewBuilder private var recentResults: some View {
        if let games = session.schedule.value?.games.filter(\.isFinal), !games.isEmpty {
            HStack(spacing: 6) {
                ForEach(Array(games.suffix(10))) { game in
                    let won = game.won(session.team.id) == true
                    let tile = RoundedRectangle(cornerRadius: 7, style: .continuous)
                    Button { open(game) } label: {
                        Text(session.sport.result(game, team: session.team.id)).font(.caption.bold())
                            .lineLimit(1).minimumScaleFactor(0.6).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .frame(maxWidth: .infinity).frame(minHeight: 34)
                            .foregroundStyle(won ? HubBallTheme.winText : HubBallTheme.lossText)
                            .background(won ? HubBallTheme.winBackground : HubBallTheme.lossBackground, in: tile)
                            .overlay { tile.strokeBorder(won ? HubBallTheme.winBorder : HubBallTheme.lossBorder) }
                    }.accessibilityLabel("\(session.sport.result(game, team: session.team.id)) against \(game.opponent(session.team.id).name)")
                        .accessibilityIdentifier("\(session.sport.key).recentGame.\(game.id)")
                }
            }
        }
    }

    @ViewBuilder private var homeStandings: some View {
        if let standing = session.standing, let all = session.standings.value {
            let rows = all.filter { $0.conference == standing.conference }.sorted { $0.rank < $1.rank }
            let hasGap = rows.count >= 4 && standing.rank > 5 && rows.contains { $0.id == standing.id }
            let displayedRows = hasGap ? Array(rows.prefix(4)) + [standing] : Array(rows.prefix(5))
            VStack(spacing: 0) {
                    if typeSize.usesExpandedReadingLayout {
                        Button("Full standings") { navigate("standings") }
                            .font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("\(session.sport.key).homeStandings")
                        ForEach(displayedRows) { row in
                            if hasGap && row.id == standing.id { standingsGap }
                            LabTeamLink(sport: session.sport, teamID: row.id) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("\(row.rank). \(session.sport.team(row.id)?.fullName ?? row.id)").font(.headline)
                                Text("\(session.sport.record(row)) · \(session.sport.metric(row)) \(session.sport.standingsMetric) · \(row.streak)").font(.body)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12).padding(.vertical, 8)
                            }
                            if !hasGap || row.id != displayedRows[3].id { Divider().overlay(AppColor.rule) }
                        }
                    } else {
                    Button { navigate("standings") } label: {
                    HStack(spacing: 8) {
                        Text("Team").frame(maxWidth: .infinity, alignment: .leading)
                        Text("W").frame(width: 30)
                        Text("L").frame(width: 30)
                        Text(session.sport == .nhl ? "OT" : session.sport.standingsMetric).frame(width: 38)
                        Text(session.sport == .nhl ? "PTS" : "STRK").frame(width: 48)
                    }.font(AppFont.label.weight(.bold))
                        .padding(.leading, 10).padding(.vertical, 4).background(AppColor.nightRaised)
                    }.buttonStyle(.plain)
                        .accessibilityHint("Opens the full standings")
                        .accessibilityIdentifier("\(session.sport.key).homeStandings")
                    Divider().overlay(AppColor.boneDim)
                    ForEach(displayedRows) { row in
                        if hasGap && row.id == standing.id { standingsGap }
                        LabTeamLink(sport: session.sport, teamID: row.id) {
                        HStack(spacing: 8) {
                            Text("\(row.rank)").foregroundStyle(AppColor.boneMuted).frame(width: 22)
                            Text(session.sport.team(row.id)?.placeName ?? row.id).fontWeight(row.id == session.team.id ? .bold : .regular)
                                .foregroundStyle(AppColor.bone)
                                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(row.wins)").frame(width: 30)
                            Text("\(row.losses)").frame(width: 30)
                            Text(session.sport == .nhl ? row.overtimeLosses ?? "—" : session.sport.metric(row)).frame(width: 38)
                            Text(session.sport == .nhl ? row.points ?? "—" : row.streak).frame(width: 48)
                        }.font(AppFont.bodySmall).monospacedDigit().padding(.vertical, 4)
                            .background(row.id == session.team.id ? HubBallTheme.activeRowHighlight : .clear)
                        }
                        if !hasGap || row.id != displayedRows[3].id { Divider().overlay(AppColor.rule) }
                    }
                    }
            }
            .hubBallGlassCard(cornerRadius: 10)
        }
    }

    private var upcomingGames: [NBAGame] {
        session.homeUpcomingGames
    }

    private var latestGame: NBAGame? {
        session.homeFinalGames.last
    }

    private var supportsLastGameHighlight: Bool {
        !LabStatsConfiguration.enabled && [.nba, .nfl, .nhl].contains(session.sport)
    }

    private func latestGameHighlightRow(_ highlight: LabLastGameHighlight, game: NBAGame) -> some View {
        Button { open(game) } label: {
            Group {
                if typeSize.usesExpandedReadingLayout {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(highlight.playerName)
                            .fontWeight(.semibold)
                            .foregroundStyle(AppColor.bone)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(highlight.statLine)
                            .monospacedDigit()
                            .foregroundStyle(AppColor.boneDim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        ViewThatFits(in: .horizontal) {
                            Text(highlight.playerName).fixedSize(horizontal: true, vertical: false)
                            Text(LabLeaderTable.shortName(highlight.playerName))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .fontWeight(.semibold)
                        .foregroundStyle(AppColor.bone)
                        Spacer(minLength: 4)
                        Text(highlight.statLine)
                            .monospacedDigit()
                            .foregroundStyle(AppColor.boneDim)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .layoutPriority(1)
                    }
                }
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(highlight.playerName), \(highlight.accessibilityStatLine)")
        .accessibilityHint("Opens game details")
        .accessibilityIdentifier("\(session.sport.key).latestGameHighlight")
    }

    @ViewBuilder private var upcomingSchedule: some View {
        if !upcomingGames.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(upcomingGames) { game in
                    scheduleRow(game, isResult: false)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .hubBallGlassCard(cornerRadius: 10)
        }
    }

    private func scheduleRow(_ game: NBAGame, isResult: Bool) -> some View {
        let opponent = game.opponent(session.team.id)
        let location = isResult ? session.sport.result(game, team: session.team.id, abbreviated: false) : (game.home.teamID == session.team.id ? "vs" : "@")
        let showScore = isResult || game.isLive
        let detail = showScore ? "\(game.side(session.team.id).score.map(String.init) ?? "–")–\(opponent.score.map(String.init) ?? "–")" : scheduleTime(game.date)
        let liveClock = liveClockLabel(game)
        let details = Button { open(game) } label: {
            Group {
                if typeSize.usesExpandedReadingLayout {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) { scheduleDetails(game, detail: detail) }
                        VStack(alignment: .leading, spacing: 4) {
                            scheduleStatus(game)
                            Text(detail).monospacedDigit()
                        }
                    }
                } else {
                    // Reserve the original date/time columns before giving the
                    // opponent its remaining width. Only large text may stack.
                    HStack(alignment: .firstTextBaseline, spacing: 10) { scheduleDetails(game, detail: detail) }
                        .fixedSize(horizontal: true, vertical: false)
                }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel("Game details: \(opponent.name), \(liveClock ?? game.date.formatted(date: .complete, time: .omitted)), \(detail)")
            .accessibilityIdentifier(isResult ? "\(session.sport.key).latestGame" : "\(session.sport.key).upcoming.\(game.id)")
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(location).fontWeight(isResult ? .bold : .regular)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: scheduleLocationWidth, alignment: .leading)
                LabTeamLink(sport: session.sport, teamID: opponent.teamID, identifier: "\(session.sport.key).homeOpponent.\(game.id)",
                            gameAction: session.sport == .nfl ? { open(game) } : nil) {
                    Text(scheduleOpponent(opponent))
                        .foregroundStyle(HubBallTheme.accentBlue)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !typeSize.usesExpandedReadingLayout { details }
            }
            if typeSize.usesExpandedReadingLayout { details.padding(.leading, scheduleLocationWidth + 10) }
        }
        .font(AppFont.bodySmall)
        .foregroundStyle(AppColor.bone)
        .frame(maxWidth: .infinity, minHeight: typeSize.usesExpandedReadingLayout ? 44 : 26, alignment: .leading)
    }

    private var homeLeaders: some View {
        LabHomeLeaderTable(session: session)
            .background(GeometryReader { geometry in
                Color.clear.preference(key: LabTopFiveFrameKey.self, value: geometry.frame(in: .global))
            })
    }

    private var teamMenuContent: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(LabFavorites.sorted(session.sport.teams, stored: favorites)) { team in
                    HStack(spacing: 0) {
                    Button {
                        showingTeams = false
                        teamID = team.id
                    } label: {
                        HStack(spacing: 12) {
                            Image(team.logoAssetName)
                                .renderingMode(.original)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 26, height: 26)
                                .accessibilityHidden(true)
                            Text(team.fullName).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            if teamID == team.id {
                                Image(systemName: "checkmark").foregroundStyle(AppColor.amber)
                            }
                        }
                        .font(AppFont.body)
                        .foregroundStyle(AppColor.bone)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.horizontal, 16).padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(teamID == team.id ? .isSelected : [])
                    .accessibilityIdentifier("\(session.sport.key).team.\(team.id)")
                    LabFavoriteButton(team: team)
                        .padding(.trailing, 12)
                    }
                    let ordered = LabFavorites.sorted(session.sport.teams, stored: favorites)
                    let lastFavorite = ordered.last { LabFavorites.contains($0, stored: favorites) }
                    if team.id == lastFavorite?.id {
                        Rectangle().fill(AppColor.boneMuted).frame(height: 3).padding(.vertical, 4)
                            .accessibilityHidden(true)
                    } else { Divider().frame(height: 1).overlay(AppColor.rule) }
                }
            }
        }
        // Ten standard-size rows, including their separators.
        .frame(width: 300, height: 570)
        .accessibilityIdentifier("\(session.sport.key).teamMenu")
    }

    private func scheduleOpponent(_ opponent: NBASide) -> String {
        guard let team = session.sport.team(opponent.teamID) else { return opponent.name }
        return team.placeName
    }

    private func liveClockLabel(_ game: NBAGame) -> String? {
        guard session.sport == .nba, game.isLive else { return nil }
        let trimmed = game.status.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.caseInsensitiveCompare("Live") != .orderedSame else { return nil }
        return trimmed
    }

    @ViewBuilder private func scheduleDetails(_ game: NBAGame, detail: String) -> some View {
        scheduleStatus(game)
            .frame(width: scheduleDateWidth, alignment: .leading)
        Text(detail)
            .monospacedDigit()
            .fixedSize()
            .frame(width: scheduleTimeWidth, alignment: .trailing)
    }

    @ViewBuilder private func scheduleStatus(_ game: NBAGame) -> some View {
        if game.isLive {
            if session.homeGameIsFresh(game) {
                if let liveClock = liveClockLabel(game) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        HomeLiveLabel()
                        Text(liveClock)
                            .monospacedDigit()
                            .foregroundStyle(AppColor.boneDim)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                } else {
                    HomeLiveLabel()
                }
            } else if let liveClock = liveClockLabel(game) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Saved")
                        .foregroundStyle(AppColor.boneMuted)
                        .fixedSize()
                    Text(liveClock)
                        .monospacedDigit()
                        .foregroundStyle(AppColor.boneDim)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            } else {
                Text("Last update").foregroundStyle(AppColor.boneMuted).fixedSize()
            }
        } else {
            scheduleDateLabel(game.date).fixedSize()
        }
    }

    private func scheduleDateLabel(_ date: Date) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(date, format: .dateTime.weekday(.abbreviated).locale(Locale(identifier: "en_US")))
                .frame(width: scheduleWeekdayWidth, alignment: .leading)
            Text(scheduleDate(date))
        }
        .accessibilityElement(children: .combine)
    }

    private func scheduleTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateFormat = "h:mma"
        return formatter.string(from: date).lowercased()
    }

    private func scheduleDate(_ date: Date) -> String {
        let day = Calendar.current.component(.day, from: date)
        let suffix: String
        switch day % 100 {
        case 11...13: suffix = "th"
        default:
            switch day % 10 {
            case 1: suffix = "st"
            case 2: suffix = "nd"
            case 3: suffix = "rd"
            default: suffix = "th"
            }
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateFormat = "MMM d"
        let dayText = formatter.string(from: date)
        return "\(dayText)\(suffix)"
    }
}

struct NBAFigure: View {
    let value: String
    let label: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(AppFont.numberLarge).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(AppColor.boneDim)
        }
    }
}

struct HomeLiveLabel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate * .pi * 2 / 2.5
            Text("Live")
                .foregroundStyle(Color.orange)
                .opacity(reduceMotion ? 1 : 0.65 + 0.35 * cos(phase))
        }
        .fixedSize()
    }
}

struct NBAScoreCard: View {
    let game: NBAGame
    let team: NBATeam
    var verifiedLive = true
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var liveClockText: String? {
        guard team.sport == .nba, game.isLive else { return nil }
        let trimmed = game.status.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.caseInsensitiveCompare("Live") != .orderedSame else { return nil }
        return trimmed
    }
    var body: some View {
        if typeSize.usesExpandedReadingLayout {
            VStack(alignment: .leading, spacing: 12) {
                Text(game.date, format: .dateTime.month(.abbreviated).day()).font(.headline)
                Text(game.isLive ? ((verifiedLive ? "In progress" : "Saved score") + (liveClockText.map { " · \($0)" } ?? "")) : game.status)
                    .font(AppFont.bodySmall)
                    .monospacedDigit()
                ForEach([game.away, game.home], id: \.teamID) { side in
                    VStack(alignment: .leading, spacing: 4) {
                        LabTeamLink(sport: team.sport, teamID: side.teamID, identifier: "\(team.sport.key).boxTeam.\(side.teamID)") { Text(side.name).font(.headline) }
                        Text(game.completed || game.isLive ? (side.score.map(String.init) ?? "—") : "—").font(.title2).fixedSize(horizontal: true, vertical: false)
                    }
                }
                Text(verdict).font(AppFont.bodySmall)
                Label("Box score", systemImage: "arrow.up.right").font(AppFont.bodySmall)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(12).background(AppColor.nightRaised)
        } else {
        VStack(spacing: 0) {
            HStack {
                Text(game.date, format: .dateTime.month(.abbreviated).day())
                    .font(.headline.weight(.bold))
                Text(game.isLive ? ((verifiedLive ? "LIVE" : "SAVED") + (liveClockText.map { " · \($0)" } ?? "")) : (game.isFinal ? "FINAL" : game.status.uppercased()))
                    .font(AppFont.label)
                    .monospacedDigit()
                    .foregroundStyle(AppColor.amber)
                Spacer()
                Text(team.sport == .mlb ? "R" : team.sport == .nhl ? "G" : "PTS").font(AppFont.label).frame(width: 50)
            }.padding(12).background(AppColor.nightRaised)
            Divider().overlay(AppColor.boneDim)
            ForEach([game.away, game.home], id: \.teamID) { side in
                HStack {
                    LabTeamLink(sport: team.sport, teamID: side.teamID, identifier: "\(team.sport.key).boxTeam.\(side.teamID)") { Text(side.name).font(AppFont.body) }
                    Spacer()
                    Text(game.completed || game.isLive ? (side.score.map(String.init) ?? "—") : "—")
                        .font(AppFont.body).monospacedDigit()
                        .foregroundStyle(side.teamID == team.id ? AppColor.amber : AppColor.bone)
                        .frame(width: 50)
                }.padding(12)
                Divider().overlay(AppColor.rule)
            }
            HStack {
                Text(verdict).font(AppFont.label).foregroundStyle(AppColor.boneMuted)
                Spacer()
                Label("Box score", systemImage: "arrow.up.right").font(AppFont.label).foregroundStyle(AppColor.amber)
            }.padding(12)
        }.background(AppColor.nightRaised)
        }
    }
    private var verdict: String {
        if let won = game.won(team.id), game.home.teamID == team.id || game.away.teamID == team.id {
            return "\(team.name) \(won ? "win" : "fall") \(game.home.teamID == team.id ? "at home" : "on the road")"
        }
        return game.status
    }
}

nonisolated struct NBACourtMark: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addRect(rect.insetBy(dx: 10, dy: 10))
        p.addEllipse(in: CGRect(x: rect.midX - 32, y: rect.midY - 32, width: 64, height: 64))
        p.move(to: CGPoint(x: 10, y: rect.midY)); p.addLine(to: CGPoint(x: rect.maxX - 10, y: rect.midY))
        p.addRect(CGRect(x: rect.midX - 30, y: 10, width: 60, height: 60))
        p.addEllipse(in: CGRect(x: rect.midX - 55, y: -40, width: 110, height: 140))
        return p
    }
}

struct NBAGameRow: View {
    let game: NBAGame
    let favorite: String
    var sport: LabSport = .nba
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(game.date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day()).font(.caption).foregroundStyle(AppColor.boneDim)
                Spacer()
                Text(game.isLive || game.completed ? game.status : game.date.formatted(date: .omitted, time: .shortened))
                    .font(.caption.bold()).foregroundStyle(game.isLive ? AppColor.amber : AppColor.boneDim)
            }
            ForEach([game.away, game.home], id: \.teamID) { side in
                HStack(spacing: 10) {
                    LabTeamLogo(teamID: side.teamID, size: 30, sport: sport)
                    Text(side.name).font(.subheadline.weight(side.teamID == favorite ? .bold : .regular))
                    Spacer()
                    if game.isLive || game.completed { Text(side.score.map(String.init) ?? "—").font(.title3.bold()).monospacedDigit() }
                    else { Text(side.teamID == game.home.teamID ? "HOME" : "AWAY").font(.caption2).foregroundStyle(AppColor.boneMuted) }
                }
            }
            if !game.broadcast.isEmpty { Text(game.broadcast).font(.caption2).foregroundStyle(AppColor.boneMuted) }
        }.nbaPanel()
    }
}

nonisolated struct StandingsGapLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: rect.midY))
        let step: CGFloat = 6
        var x: CGFloat = step
        var high = true
        while x < rect.maxX {
            path.addLine(to: CGPoint(x: x, y: high ? rect.minY : rect.maxY))
            high.toggle()
            x += step
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

/// Both Lab navigation shells reserve the same height above Home.
struct LabPageNavigationHeight: ViewModifier {
    @ScaledMetric(relativeTo: .headline) private var height = 44.0

    func body(content: Content) -> some View {
        content.frame(height: height)
    }
}

/// Five visible rows, with fixed headers and horizontally pinned player names.
private struct LabHomeLeaderTable: View {
    let session: NBASession
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedPlayer: LabPlayerSelection?
    @State private var sort: String
    @State private var ascending = false
    @State private var side = LabLeaderSide.offense
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight = LabStatTableStyle.rowHeight
    @ScaledMetric(relativeTo: .subheadline) private var fontSize = LabStatTableStyle.fontSize
    @ScaledMetric(relativeTo: .caption) private var columnWidth = LabStatTableStyle.columnWidth
    @ScaledMetric(relativeTo: .caption) private var headerHeight = LabStatTableStyle.headerHeight

    init(session: NBASession) {
        self.session = session
        _sort = State(initialValue: session.sport == .nhl ? NHLPlayerStat.points.rawValue : session.sport.leaderCategories[0].0)
    }

    private var columns: [LabLeaderColumn] {
        session.sport.homeLeaderColumns(side)
    }
    private var feed: NBALeaders? {
        guard let leaders = session.teamLeaders.value else { return nil }
        // The ESPN path supplies season-total threes in its separate section.
        guard session.sport == .nba, LabSport.nbaThreesKey == "threePointFieldGoalsMade",
              let threes = session.seasonThreePointers.value?.categories.first(where: { $0.id == LabSport.nbaThreesKey }) else { return leaders }
        return NBALeaders(season: leaders.season,
                          categories: leaders.categories.filter { $0.id != threes.id } + [threes])
    }
    private var rows: [LabLeaderRow] {
        LabLeaderTable.homeRows(feed, sport: session.sport, sort: sort, ascending: ascending, side: side)
    }
    private var cellHeight: CGFloat { LabSport.allCases.contains(session.sport) ? rowHeight * (24.0 / 30.0) : rowHeight }
    private var headingHeight: CGFloat { LabSport.allCases.contains(session.sport) ? headerHeight * (28.0 / 36.0) : headerHeight }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let players = rows
            if feed != nil || (session.sport != .nhl && session.teamLeaders.validity == nil) {
            GeometryReader { geometry in
                let nameFraction = session.sport == .nba ? 0.28 : [LabSport.nfl, .mlb, .nhl].contains(session.sport) ? 0.30 : 0.34
                let nameWidth = min(geometry.size.width * nameFraction, 200)
                let availableWidth = geometry.size.width - nameWidth
                // Readable columns swipe horizontally while names stay pinned.
                let width = min(columnWidth, availableWidth)
                let contentWidth = nameWidth + max(availableWidth, width * CGFloat(columns.count))
                // A single horizontal scroller keeps headers and values aligned.
                // Only the rows scroll vertically; names cover the stats sliding beneath them.
                ScrollView(.horizontal) {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            Group {
                                if [.nfl, .mlb, .nhl].contains(session.sport) { footballSidePicker }
                                else { header("name", title: "PLAYER", label: "Player name") }
                            }
                            .frame(width: nameWidth, height: headingHeight)
                            .background(AppColor.nightRaised)
                            .overlay(alignment: .trailing) { Rectangle().fill(AppColor.rule).frame(width: 1) }
                            .visualEffect { content, geometry in
                                content.offset(x: -geometry.frame(in: .scrollView(axis: .horizontal)).minX)
                            }
                            .zIndex(1)
                            ForEach(columns) { column in
                                header(column.id, title: column.short, label: column.label)
                                    .frame(width: width, height: headingHeight)
                            }
                        }
                        .frame(width: contentWidth, alignment: .leading)
                        .background(AppColor.nightRaised)
                        ScrollView(.vertical) {
                            LazyVStack(spacing: 0) {
                                ForEach(players) { row in
                                    HStack(spacing: 0) {
                                        let short = LabLeaderTable.shortName(row.name)
                                        let duplicate = players.contains { $0.id != row.id && LabLeaderTable.shortName($0.name) == short }
                                        Button {
                                            LabPilotMeasurements.begin("profile", key: row.athleteID)
                                            selectedPlayer = LabPlayerSelection(row: row, sport: session.sport)
                                        } label: {
                                            Text(duplicate ? row.name : short)
                                                .font(.system(size: fontSize))
                                                .lineLimit(1).minimumScaleFactor(0.6).allowsTightening(true)
                                                .padding(.horizontal, 5)
                                                .frame(width: nameWidth, height: cellHeight, alignment: .leading)
                                                .background(AppColor.nightRaised)
                                                .accessibilityLabel(row.name)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityHint("Open player profile")
                                        .accessibilityIdentifier("\(session.sport.key).homeLeader.\(row.athleteID)")
                                        .overlay(alignment: .trailing) { Rectangle().fill(AppColor.rule).frame(width: 1) }
                                        .visualEffect { content, geometry in
                                            content.offset(x: -geometry.frame(in: .scrollView(axis: .horizontal)).minX)
                                        }
                                        .zIndex(1)
                                        ForEach(columns) { column in
                                            let value = LabLeaderTable.display(row.stats[column.id])
                                            Text(value)
                                                .font(.system(size: fontSize).monospacedDigit())
                                                .lineLimit(1).minimumScaleFactor(0.6)
                                                .foregroundStyle(sort == column.id ? AppColor.bone : AppColor.boneDim)
                                                .frame(width: width, height: cellHeight)
                                                .background(sort == column.id ? AppColor.amber.opacity(0.05) : .clear)
                                                .accessibilityLabel("\(row.name), \(column.label), \(value)")
                                                .accessibilityIdentifier("\(session.sport.key).homeLeaders.cell.\(row.athleteID).\(column.id)")
                                        }
                                    }
                                    .frame(width: contentWidth, alignment: .leading)
                                    .background(AppColor.nightRaised)
                                    .overlay(alignment: .bottom) { Divider().overlay(AppColor.rule) }
                                }
                            }
                        }
                        .frame(height: cellHeight * 5)
                        .scrollBounceBehavior(.basedOnSize, axes: .vertical)
                        .accessibilityIdentifier("\(session.sport.key).homeLeaders.players")
                        .id("\(side.rawValue)-\(sort)-\(ascending)")
                    }
                    .frame(width: contentWidth)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .id([LabSport.nfl, .mlb, .nhl].contains(session.sport) ? side.rawValue : "all")
                .accessibilityIdentifier("\(session.sport.key).homeLeaders.statsTable")
            }
            .frame(height: headingHeight + cellHeight * 5)
            .hubBallGlassCard(cornerRadius: 10)
            if players.isEmpty, feed != nil {
                Text([LabSport.nfl, .mlb, .nhl].contains(session.sport) ? "No player stats available." : "No leaders available for this category.")
                    .font(.caption).foregroundStyle(AppColor.boneMuted)
            }
            Text("Tap a column to sort · Scroll for more players · Swipe for more stats")
                .font(.caption2).foregroundStyle(AppColor.boneMuted)
            } else if session.sport == .nhl && session.teamLeaders.loading {
                ProgressView("Loading player statistics…")
            } else {
                Text("Player statistics unavailable").font(.subheadline).foregroundStyle(AppColor.boneDim)
            }
            NBASectionStatus(section: session.teamLeaders)
            if session.sport == .nba, LabSport.nbaThreesKey == "threePointFieldGoalsMade" {
                NBASectionStatus(section: session.seasonThreePointers)
            }
        }
        .sheet(item: $selectedPlayer) { selection in LabPlayerProfileView(selection: selection, session: session) }
        .onChange(of: side) { _, value in
            sort = session.sport == .nhl ? (value == .offense ? NHLPlayerStat.points.rawValue : NHLPlayerStat.wins.rawValue) : session.sport == .mlb ? (value == .offense ? MLBPlayerStat.homeRuns.rawValue : MLBPlayerStat.pitchStrikeouts.rawValue) : (value == .offense ? NFLPlayerStat.passYards.leaderKey : NFLPlayerStat.tackles.leaderKey)
            ascending = false
        }
    }

    private var footballSidePicker: some View {
        HStack(spacing: 2) {
            ForEach(LabLeaderSide.allCases, id: \.self) { value in
                Button { side = value } label: {
                    Text(session.sport == .nhl ? (value == .offense ? "SKT" : "G") : session.sport == .mlb ? (value == .offense ? "BAT" : "PIT") : (value == .offense ? "OFF" : "DEF"))
                        .font(.caption2.weight(.bold)).lineLimit(1).minimumScaleFactor(0.65)
                        .foregroundStyle(side == value ? AppColor.amber : AppColor.boneMuted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(side == value ? AppColor.boneMuted.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(session.sport == .nhl ? (value == .offense ? "Skaters" : "Goalies") : session.sport == .mlb ? (value == .offense ? "Batting" : "Pitching") : value.rawValue)
                .accessibilityAddTraits(side == value ? .isSelected : [])
                .accessibilityIdentifier("\(session.sport.key).homeLeaders.side.\(value == .offense ? "offense" : "defense")")
            }
        }.padding(2)
    }

    private func header(_ key: String, title: String, label: String) -> some View {
        NBAPlayerSortHeader(title: title, label: label, selected: sort == key, ascending: ascending) {
            if sort == key { ascending.toggle() }
            else { sort = key; ascending = key == "name" }
        }
        .accessibilityAddTraits(sort == key ? .isSelected : [])
        .accessibilityHint("Tap to sort; tap again to reverse order")
        .accessibilityIdentifier("\(session.sport.key).homeLeaders.\(key)")
    }
}
