import SwiftUI

nonisolated struct LabCalendarWeek: Identifiable {
    let days: [Date]
    var id: Date { days[0] }

    static func weeks(containing date: Date, calendar: Calendar = .current) -> [Self] {
        let day = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: day)
        let start = calendar.date(byAdding: .day, value: 1 - weekday, to: day)!
        return (0..<4).map { week in
            Self(days: (0..<7).compactMap { calendar.date(byAdding: .day, value: week * 7 + $0, to: start) })
        }
    }

    static func games(on day: Date, in games: [NBAGame], calendar: Calendar = .current) -> [NBAGame] {
        games.filter { calendar.isDate($0.date, inSameDayAs: day) }.sorted { $0.date < $1.date }
    }
}

/// One shared row width. Sparse NBA/NHL weeks keep the three-game card size; NFL
/// gives each off day one share and each game day two shares of the same row.
nonisolated struct LabCalendarRowMetrics {
    let widths: [CGFloat]
    let spacing: CGFloat

    init(width: CGFloat, occupied: [Bool], emptyWidth: CGFloat = 18, spacing: CGFloat = 4, sport: LabSport? = nil, minimumGameColumns: Int = 3) {
        let count = occupied.count, games = occupied.filter { $0 }.count
        guard count > 0 else { widths = []; self.spacing = 0; return }
        let gaps = CGFloat(max(0, count - 1)), available = max(0, width)
        let gap = min(spacing, gaps > 0 ? available / gaps : 0)
        let content = max(0, available - gaps * gap)
        let thin = min(emptyWidth, content / CGFloat(count))
        if sport == .nfl {
            self.spacing = gap
            let share = content / CGFloat(count + games)
            widths = occupied.map { $0 ? share * 2 : share }
        } else if games == 0 {
            widths = Array(repeating: thin, count: count)
            self.spacing = gaps > 0 ? max(0, (available - thin * CGFloat(count)) / gaps) : 0
        } else {
            self.spacing = gap
            let referenceGames = sport == .nba || sport == .nhl ? max(games, min(minimumGameColumns, count)) : games
            let gameWidth = max(0, (content - CGFloat(count - referenceGames) * thin) / CGFloat(referenceGames))
            let offWidth = games < count ? max(0, (content - CGFloat(games) * gameWidth) / CGFloat(count - games)) : 0
            widths = occupied.map { $0 ? gameWidth : offWidth }
        }
    }
}

struct LabTeamCalendar: View {
    let games: [NBAGame]
    let sport: LabSport
    let teamID: String
    let open: (NBAGame) -> Void
    var availableHeight: CGFloat? = nil
    var teamRecords: [String: String] = [:]
    @State private var anchor = Date.now
    @State private var browsed = false
    @State private var availableWidth: CGFloat = 350
    @State private var gridOffset: CGFloat = 52
    @State private var weekdayHeaderHeight: CGFloat = 12
    @Environment(\.dynamicTypeSize) private var typeSize
    private let calendar = Calendar.current
    private var weeks: [LabCalendarWeek] { LabCalendarWeek.weeks(containing: anchor) }

    var body: some View {
        VStack(spacing: typeSize.isAccessibilitySize ? 10 : 8) {
            rangeNavigation
            grid
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("\(sport.key).calendar.content")).minY } action: { gridOffset = $0 }
        }
        .coordinateSpace(name: "\(sport.key).calendar.content")
        .onAppear { if !browsed { anchor = .now } }
        .onChange(of: calendar.startOfDay(for: .now)) { _, _ in if !browsed { anchor = .now } }
    }

    @ViewBuilder private var rangeNavigation: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 4) {
                rangeTitle
                HStack { previousWeeks; Spacer(); today; Spacer(); nextWeeks }
            }
        } else {
            HStack { previousWeeks; rangeTitle; today; nextWeeks }
        }
    }
    private var rangeTitle: some View {
        Text(rangeLabel).font(.headline)
            .lineLimit(1).minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity).accessibilityIdentifier("\(sport.key).calendar.range")
    }
    private var rangeLabel: String {
        guard let first = weeks.first?.days.first, let last = weeks.last?.days.last else { return "" }
        let formatter = DateIntervalFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: first, to: last)
    }
    private var previousWeeks: some View {
        Button { moveWeeks(-1) } label: {
            Image(systemName: "chevron.left").frame(width: 44, height: 44)
        }.buttonStyle(.plain)
            .accessibilityLabel("Previous four weeks")
            .accessibilityIdentifier("\(sport.key).calendar.previous")
    }
    private var nextWeeks: some View {
        Button { moveWeeks(1) } label: {
            Image(systemName: "chevron.right").frame(width: 44, height: 44)
        }.buttonStyle(.plain).accessibilityLabel("Next four weeks")
            .accessibilityIdentifier("\(sport.key).calendar.next")
    }
    private var today: some View {
        Button("Today") { anchor = .now; browsed = false }
            .buttonStyle(.plain).font(.caption.weight(.semibold)).frame(minHeight: 44)
            .accessibilityIdentifier("\(sport.key).calendar.today")
    }

    @ViewBuilder private var grid: some View {
        // A single horizontal canvas at accessibility sizes keeps all four weeks
        // equally wide without shrinking the user's chosen game text size.
        if typeSize.isAccessibilitySize {
            ScrollView(.horizontal) {
                weekRows(width: max(availableWidth, accessibleWidth))
            }
            .fixedSize(horizontal: false, vertical: true)
            .scrollBounceBehavior(.basedOnSize)
            .accessibilityIdentifier("\(sport.key).calendar.weeks")
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if $0 > 0 { availableWidth = $0 } }
        } else {
            weekRows(width: availableWidth)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if $0 > 0 { availableWidth = $0 } }
        }
    }

    private var minimumGameColumns: Int {
        // Hockey keeps one game-card width across the entire visible calendar,
        // even when a four-game week sits beside a two- or three-game week.
        guard sport == .nhl else { return 3 }
        return max(3, weeks.map { week in
            week.days.filter { !LabCalendarWeek.games(on: $0, in: games).isEmpty }.count
        }.max() ?? 0)
    }

    private var accessibleWidth: CGFloat {
        guard typeSize.isAccessibilitySize else { return 0 }
        return weeks.map { week in
            let actual = week.days.filter { !LabCalendarWeek.games(on: $0, in: games).isEmpty }.count
            if sport == .nfl, actual > 0 { return CGFloat(7 + actual) * 55 + 24 }
            let count = (sport == .nba || sport == .nhl) && actual > 0 ? max(minimumGameColumns, actual) : actual
            return CGFloat(count) * 110 + CGFloat(7 - count) * 40 + 24
        }.max() ?? 0
    }

    private var weekSpacing: CGFloat { typeSize.isAccessibilitySize ? 12 : 18 }
    private var compactNFL: Bool { sport == .nfl && !typeSize.isAccessibilitySize }
    private var dayHeight: CGFloat {
        guard !typeSize.isAccessibilitySize, let availableHeight else { return 82 }
        let headers = CGFloat(weeks.count) * (weekdayHeaderHeight + 2)
        let gaps = CGFloat(weeks.count - 1) * weekSpacing
        return max(compactNFL ? 86 : 60, (availableHeight - gridOffset - headers - gaps) / CGFloat(weeks.count))
    }

    private func weekRows(width: CGFloat) -> some View {
        VStack(spacing: weekSpacing) {
            ForEach(weeks) { week in
                let occupied = week.days.map { !LabCalendarWeek.games(on: $0, in: games).isEmpty }
                let row = LabCalendarRowMetrics(width: width, occupied: occupied, emptyWidth: typeSize.isAccessibilitySize ? 40 : 18, sport: sport, minimumGameColumns: minimumGameColumns)
                VStack(spacing: typeSize.isAccessibilitySize ? 4 : 2) {
                    HStack(spacing: row.spacing) {
                        ForEach(Array(week.days.enumerated()), id: \.element) { index, day in
                            Text(calendar.shortWeekdaySymbols[calendar.component(.weekday, from: day) - 1])
                                .font(typeSize.isAccessibilitySize ? .caption2.weight(.semibold) : .system(size: 10, weight: .semibold))
                                .foregroundStyle(AppColor.boneDim)
                                .lineLimit(1).minimumScaleFactor(0.6)
                                .frame(width: row.widths[index])
                                .accessibilityLabel(calendar.weekdaySymbols[calendar.component(.weekday, from: day) - 1])
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("\(sport.key).calendar.weekday.\(day.timeIntervalSinceReferenceDate)")
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { weekdayHeaderHeight = $0 }
                    HStack(alignment: .top, spacing: row.spacing) {
                        ForEach(Array(week.days.enumerated()), id: \.element) { index, day in
                            dayCell(day)
                                .frame(width: row.widths[index])
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: width, alignment: .leading)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("\(sport.key).calendar.week.\(week.id.timeIntervalSinceReferenceDate)")
            }
        }
    }

    private func dayCell(_ day: Date) -> some View {
        let entries = LabCalendarWeek.games(on: day, in: games)
        let isToday = calendar.isDateInToday(day)
        let hasHomeGame = entries.contains { $0.home.teamID == teamID }
        let content = VStack(alignment: .center, spacing: typeSize.isAccessibilitySize ? 6 : compactNFL ? 2 : 4) {
            Text(dateLabel(day, includeMonth: !entries.isEmpty))
                .font(typeSize.isAccessibilitySize ? .caption.weight(.bold) : .system(size: 13, weight: .bold))
                .lineLimit(1).minimumScaleFactor(entries.isEmpty ? 0.35 : 0.5)
                .allowsTightening(true)
                .foregroundStyle(Color.white)
                .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
                .accessibilityIdentifier("\(sport.key).calendar.day.\(day.timeIntervalSinceReferenceDate)")
            ForEach(entries) { game in
                let broadcast = sport == .nfl ? game.scheduleBroadcast(for: sport) : ""
                VStack(alignment: .center, spacing: typeSize.isAccessibilitySize ? 5 : sport == .nfl ? 1 : 3) {
                    let opponent = game.opponent(teamID)
                    LabTeamLink(sport: sport, teamID: opponent.teamID,
                                gameAction: sport == .nfl ? { open(game) } : nil) {
                        VStack(spacing: 1) {
                            Text((game.away.teamID == teamID ? "@ " : "") + (sport.team(opponent.teamID)?.name ?? opponent.name))
                                .font(typeSize.isAccessibilitySize ? .body.weight(.semibold) : .system(size: 14, weight: .semibold))
                                .lineLimit(compactNFL ? 1 : 2).minimumScaleFactor(0.7).allowsTightening(true)
                            if let record = teamRecords[opponent.teamID] {
                                Text(record).monospacedDigit()
                                    .font(typeSize.isAccessibilitySize ? .caption : .system(size: 11))
                                    .foregroundStyle(AppColor.boneDim)
                                    .lineLimit(1).minimumScaleFactor(0.75)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                    }
                    Button { open(game) } label: {
                        VStack(spacing: 1) {
                            Text(detail(game))
                                .font(typeSize.isAccessibilitySize ? .body : .system(size: 11))
                                .monospacedDigit()
                                .lineLimit(game.isLive ? nil : 1).minimumScaleFactor(0.75)
                                .foregroundStyle(game.isLive ? AppColor.amber : AppColor.boneDim)
                            if !broadcast.isEmpty {
                                Text(broadcast)
                                    .font(typeSize.isAccessibilitySize ? .caption : .system(size: 11, weight: .semibold))
                                    .foregroundStyle(AppColor.bone)
                                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2).minimumScaleFactor(0.75)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel("Game details: \(game.away.teamID == teamID ? "Away at" : "Home against") \(opponent.name), \(game.date.formatted(date: .complete, time: .omitted)), \(detail(game))\(broadcast.isEmpty ? "" : ", \(broadcast)")")
                        .accessibilityIdentifier("\(sport.key).games.row.\(game.id)")
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 44, alignment: .top)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.vertical, typeSize.isAccessibilitySize ? 7 : compactNFL ? 4 : 5).padding(.horizontal, entries.isEmpty ? 1 : 4)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: typeSize.isAccessibilitySize ? 170 : dayHeight, alignment: .top)
        return Group {
            if typeSize.isAccessibilitySize {
                content
            } else {
                // Every box has the same height. Extra games stay reachable
                // inside their own date without stretching an entire week.
                ScrollView(.vertical) { content }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: dayHeight)
                    .accessibilityIdentifier("\(sport.key).calendar.games.\(day.timeIntervalSinceReferenceDate)")
            }
        }
        .background(hasHomeGame ? Color(hubHex: "#254A49") : isToday ? AppColor.amber.opacity(0.09) : entries.isEmpty ? AppColor.nightRaised.opacity(0.55) : AppColor.nightCell,
                    in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(isToday ? AppColor.amber : AppColor.rule.opacity(0.65), lineWidth: isToday ? 1.5 : 0.75))
        .accessibilityElement(children: .contain)
        .accessibilityValue(entries.isEmpty ? "No games" : "\(entries.count) \(entries.count == 1 ? "game" : "games")")
        .accessibilityIdentifier("\(sport.key).calendar.\(entries.isEmpty ? "offDay" : "gameDay").\(day.timeIntervalSinceReferenceDate)")
    }

    private func dateLabel(_ day: Date, includeMonth: Bool) -> String {
        let ordinal = NumberFormatter()
        ordinal.locale = Locale(identifier: "en_US")
        ordinal.numberStyle = .ordinal
        let number = calendar.component(.day, from: day)
        let label = ordinal.string(from: NSNumber(value: number)) ?? String(number)
        guard includeMonth else { return label }
        let month = DateFormatter()
        month.locale = Locale(identifier: "en_US_POSIX")
        month.calendar = calendar
        month.timeZone = calendar.timeZone
        month.dateFormat = "MMM"
        return month.string(from: day) + " " + label
    }

    private func detail(_ game: NBAGame) -> String {
        if game.isFinal || game.isLive {
            let score = "\(game.side(teamID).score.map(String.init) ?? "—")–\(game.opponent(teamID).score.map(String.init) ?? "—")"
            if game.isFinal { return "\(game.won(teamID).map { $0 ? "W" : "L" } ?? "T") \(score)" }
            let status = game.status.trimmingCharacters(in: .whitespacesAndNewlines)
            return status.isEmpty ? score : "\(score) · \(status)"
        }
        if game.completed || ["postpon", "cancel", "TBD"].contains(where: { game.status.localizedCaseInsensitiveContains($0) }) { return game.status }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = calendar.component(.minute, from: game.date) == 0 ? "ha" : "h:mma"
        return formatter.string(from: game.date).lowercased()
    }
    private func moveWeeks(_ offset: Int) {
        if let next = calendar.date(byAdding: .day, value: offset * 28, to: anchor) { anchor = next; browsed = true }
    }
}
