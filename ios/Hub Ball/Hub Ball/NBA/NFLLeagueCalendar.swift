import Foundation

nonisolated enum NFLLeagueCalendar {
    // Wednesday through Tuesday keeps Thursday, Sunday and Monday together,
    // including the occasional Tuesday reschedule. Official week IDs determine
    // membership once a game in that window identifies the selected week.
    static func start(_ date: Date, calendar: Calendar = .current) -> Date {
        let day = calendar.startOfDay(for: date)
        let offset = (calendar.component(.weekday, from: day) - 4 + 7) % 7
        return calendar.date(byAdding: .day, value: -offset, to: day)!
    }

    static func games(on date: Date, from games: [NBAGame], calendar: Calendar = .current) -> [NBAGame] {
        let beginning = start(date, calendar: calendar)
        let end = calendar.date(byAdding: .day, value: 7, to: beginning)!
        let ordered = games.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date }
        let inWindow = ordered.filter { $0.date >= beginning && $0.date < end }
        guard let representative = inWindow.first(where: { $0.nflWeek != nil && $0.nflSeasonType != nil }) else { return inWindow }
        return ordered.filter { $0.nflWeek == representative.nflWeek && $0.nflSeasonType == representative.nflSeasonType }
    }

    static func title(_ games: [NBAGame]) -> String {
        guard let game = games.first, let week = game.nflWeek else { return "NFL week" }
        return game.nflSeasonType == 3 ? "Postseason · Week \(week)" : "Week \(week)"
    }

    static func rangeLabel(_ date: Date) -> String {
        let beginning = start(date)
        let end = Calendar.current.date(byAdding: .day, value: 6, to: beginning)!
        return "\(beginning.formatted(.dateTime.month(.abbreviated).day())) – \(end.formatted(.dateTime.month(.abbreviated).day()))"
    }
}
