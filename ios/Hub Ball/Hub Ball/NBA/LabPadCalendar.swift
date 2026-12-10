import SwiftUI

nonisolated enum LabPadMonth {
    static func days(containing date: Date, calendar: Calendar = .current) -> [Date] {
        guard let month = calendar.dateInterval(of: .month, for: date),
              let week = calendar.dateInterval(of: .weekOfYear, for: month.start),
              let finalDay = calendar.date(byAdding: .day, value: -1, to: month.end),
              let finalWeek = calendar.dateInterval(of: .weekOfYear, for: finalDay) else { return [] }
        let count = calendar.dateComponents([.day], from: week.start, to: finalWeek.end).day ?? 0
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: week.start) }
    }
}

struct LabPadCalendar: View {
    let session: NBASession
    let width: CGFloat
    let height: CGFloat
    let open: (NBAGame) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var anchor = Date.now
    @State private var selectedDay = Calendar.current.startOfDay(for: .now)
    @State private var scope = 0
    @State private var agenda = false
    private let calendar = Calendar.current
    private var palette: LabPadPalette { LabPadPalette() }
    private var isAgenda: Bool { agenda || width < 600 || typeSize.usesExpandedReadingLayout || scope != 0 }
    private var showsDayBesideMonth: Bool { !isAgenda && width >= 850 && height <= width }
    private var days: [Date] { LabPadMonth.days(containing: anchor, calendar: calendar) }
    private var dayHeight: CGFloat { min(114, max(82, (height - 200) / CGFloat(max(1, days.count / 7)))) }
    private var teamGames: [NBAGame] {
        NBASession.mergeSchedule(session.schedule.value?.games ?? [], scoreboard: session.scoreboard.isFresh ? session.scoreboard.value ?? [] : [])
    }
    private var games: [NBAGame] {
        if scope == 0 { return teamGames }
        return (session.gamesDay.value ?? []).filter {
            scope == 2 || session.sport.team($0.home.teamID)?.conference == session.team.conference || session.sport.team($0.away.teamID)?.conference == session.team.conference
        }
    }
    private var selectedGames: [NBAGame] { LabCalendarWeek.games(on: selectedDay, in: games, calendar: calendar) }
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) { scopePicker; Spacer(); viewPicker }
                VStack(alignment: .leading, spacing: 16) { scopePicker; viewPicker }
            }
            if scope == 0 { LabPadSectionStatus(section: session.schedule) }
            else { LabPadSectionStatus(section: session.gamesDay) }
            dateNavigation
            let layout = showsDayBesideMonth ? AnyLayout(HStackLayout(alignment: .top, spacing: 18)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
            layout {
                VStack(alignment: .leading, spacing: 16) {
                    if !isAgenda { monthGrid }
                    else { agendaList }
                }.frame(maxWidth: .infinity, alignment: .topLeading)
                if !isAgenda {
                    VStack(alignment: .leading, spacing: 18) {
                        Text(selectedDay, format: .dateTime.weekday(.wide).month(.abbreviated).day()).font(.headline)
                        if let first = selectedGames.first {
                            let live = first.isLive && session.homeGameIsFresh(first)
                            LabPadGameCard(game: first, session: session, title: first.isFinal ? "Final" : live ? "Live" : "Game day",
                                           verifiedLive: live, open: { open(first) })
                            ForEach(Array(selectedGames.dropFirst())) { game in LabPadGameRow(game: game, session: session, open: { open(game) }) }
                        } else { Text("No game scheduled").foregroundStyle(palette.secondary).labPadPanel(padding: 16) }
                    }.frame(maxWidth: showsDayBesideMonth ? 272 : .infinity, alignment: .topLeading)
                        .accessibilityElement(children: .contain).accessibilityIdentifier("lab.pad.calendar.selection")
                }
            }
        }
        .onChange(of: scope, initial: true) { _, scope in
            session.setLeagueCalendarVisible(scope != 0)
        }
        .task(id: scope == 0 ? "team" : "\(selectedDay.timeIntervalSinceReferenceDate)") {
            if scope != 0 { session.selectGamesDate(selectedDay); _ = await session.load("games-day") }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("lab.pad.calendar")
    }
    private var scopePicker: some View {
        Picker("Calendar scope", selection: $scope) {
            Text("Team").tag(0); Text(session.team.conference).tag(1); Text(session.sport.rawValue).tag(2)
        }.pickerStyle(.segmented).frame(maxWidth: 440).accessibilityIdentifier("lab.pad.calendar.scope")
    }
    @ViewBuilder private var viewPicker: some View {
        if width >= 600 && !typeSize.usesExpandedReadingLayout && scope == 0 {
            Picker("Calendar view", selection: $agenda) { Text("Month").tag(false); Text("Agenda").tag(true) }
                .pickerStyle(.segmented).frame(maxWidth: 220).accessibilityIdentifier("lab.pad.calendar.view")
        }
    }
    private var dateNavigation: some View {
        ViewThatFits(in: .horizontal) {
            HStack { dateHeading; Spacer(); dateButtons }
            VStack(alignment: .leading, spacing: 16) { dateHeading; dateButtons }
        }
    }
    @ViewBuilder private var dateHeading: some View {
        if scope == 0 { Text(anchor, format: .dateTime.month(.wide).year()).font(.title2.bold()).accessibilityIdentifier("lab.pad.calendar.range") }
        else { DatePicker("Game date", selection: $selectedDay, displayedComponents: .date).datePickerStyle(.compact).accessibilityIdentifier("lab.pad.calendar.date") }
    }
    private var dateButtons: some View {
        HStack(spacing: 12) {
            Button { move(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                .accessibilityLabel(scope == 0 ? "Previous month" : "Previous day").accessibilityIdentifier("lab.pad.calendar.previous")
            Button("Today") { anchor = .now; selectedDay = calendar.startOfDay(for: .now) }.frame(minHeight: 44).accessibilityIdentifier("lab.pad.calendar.today")
            Button { move(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                .accessibilityLabel(scope == 0 ? "Next month" : "Next day").accessibilityIdentifier("lab.pad.calendar.next")
        }.buttonStyle(.bordered)
    }
    private var monthGrid: some View {
        let symbols = calendar.shortStandaloneWeekdaySymbols
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 1), count: 7), spacing: 1) {
            ForEach(0..<7, id: \.self) { index in
                Text(symbols[(index + calendar.firstWeekday - 1) % 7]).font(.caption.weight(.semibold))
                    .foregroundStyle(palette.secondary).frame(maxWidth: .infinity, minHeight: 34).background(palette.raised)
            }
            ForEach(days, id: \.self) { day in dayCell(day) }
        }
        .background(palette.line).clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).stroke(palette.line, lineWidth: 1) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("lab.pad.calendar.grid")
    }
    private func dayCell(_ day: Date) -> some View {
        let entries = LabCalendarWeek.games(on: day, in: teamGames, calendar: calendar)
        let selected = calendar.isDate(day, inSameDayAs: selectedDay)
        let inMonth = calendar.isDate(day, equalTo: anchor, toGranularity: .month)
        return Button { selectedDay = day } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(day, format: .dateTime.day()).font(.subheadline.weight(calendar.isDateInToday(day) ? .bold : .regular))
                    .frame(width: 28, height: 28)
                    .foregroundStyle(calendar.isDateInToday(day) ? palette.background : inMonth ? palette.ink : palette.secondary)
                    .background(calendar.isDateInToday(day) ? palette.accent : .clear, in: Circle())
                ForEach(Array(entries.prefix(1))) { game in
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(game.home.teamID == session.team.id ? "vs" : "at") \(game.opponent(session.team.id).abbreviation)").font(.caption.weight(.semibold))
                        if game.isFinal { Text("\(session.sport.result(game, team: session.team.id)) \(game.side(session.team.id).score ?? 0)–\(game.opponent(session.team.id).score ?? 0)").font(.caption2) }
                        else if game.isLive, session.sport == .nba, session.homeGameIsFresh(game) {
                            let liveScore = "\(game.side(session.team.id).score.map(String.init) ?? "—")–\(game.opponent(session.team.id).score.map(String.init) ?? "—")"
                            let status = game.status.trimmingCharacters(in: .whitespacesAndNewlines)
                            Text(status.isEmpty ? liveScore : "\(liveScore) · \(status)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(palette.accent)
                                .lineLimit(1).minimumScaleFactor(0.75)
                        }
                        else { Text(game.date, style: .time).font(.caption2) }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(5)
                        .background(game.home.teamID == session.team.id ? palette.accent.opacity(0.13) : palette.raised, in: RoundedRectangle(cornerRadius: 5))
                }
                if entries.count > 1 { Text("+\(entries.count - 1) more").font(.caption2) }
                Spacer(minLength: 0)
            }.padding(5).frame(maxWidth: .infinity, minHeight: dayHeight, maxHeight: dayHeight, alignment: .topLeading)
                .background(inMonth ? palette.panel : palette.background)
                .overlay { if selected { Rectangle().strokeBorder(palette.accent, lineWidth: 2) } }
        }.buttonStyle(.plain).foregroundStyle(palette.ink)
            .accessibilityLabel("\(day.formatted(date: .complete, time: .omitted)), \(entries.count) \(entries.count == 1 ? "game" : "games")")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("lab.pad.calendar.day.\(calendar.component(.day, from: day)).\(inMonth ? "current" : "adjacent")")
    }
    private var agendaList: some View {
        let filtered = scope == 0 ? games.filter { calendar.isDate($0.date, equalTo: anchor, toGranularity: .month) } : games
        return VStack(alignment: .leading, spacing: 24) {
            if filtered.isEmpty { ContentUnavailableView("No games in this view", systemImage: "calendar") }
            ForEach(LabGameDay.group(filtered)) { day in
                VStack(alignment: .leading, spacing: 12) {
                    Text(day.date, format: .dateTime.weekday(.wide).month(.abbreviated).day()).font(.headline)
                    ForEach(day.games) { game in LabPadGameRow(game: game, session: session, open: { open(game) }) }
                }.labPadPanel()
            }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("lab.pad.calendar.agenda")
    }
    private func move(_ value: Int) {
        if scope == 0 {
            guard let date = calendar.date(byAdding: .month, value: value, to: anchor) else { return }
            anchor = date; selectedDay = calendar.dateInterval(of: .month, for: date)?.start ?? date
        } else if let date = calendar.date(byAdding: .day, value: value, to: selectedDay) { selectedDay = date }
    }
}
