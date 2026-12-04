import Foundation
import Testing
@testable import Hub_Ball

@MainActor struct NFLLeagueCalendarTests {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }
    private func date(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: 20))!
    }
    private func game(_ id: String, day: Int, week: Int, phase: Int = 2) -> NBAGame {
        let side = NBASide(teamID: "17", abbreviation: "NE", name: "Patriots", score: nil, quarters: [])
        return NBAGame(id: id, date: date(day), home: side, away: side, state: "pre", status: "Scheduled", completed: false,
                       venue: "", broadcast: "", nflWeek: week, nflSeasonType: phase)
    }
    @Test func fullWeekIncludesThursdaySundayMondayAndKeepsKickoffOrder() {
        let games = [game("monday", day: 30, week: 13), game("next", day: 33, week: 14),
                     game("sunday-late", day: 29, week: 13), game("thursday", day: 26, week: 13),
                     game("previous", day: 23, week: 12)]
        let selected = NFLLeagueCalendar.games(on: date(29), from: games, calendar: calendar)
        #expect(selected.map(\.id) == ["thursday", "sunday-late", "monday"])
        #expect(NFLLeagueCalendar.title(selected) == "Week 13")
        #expect(NFLLeagueCalendar.games(on: date(26), from: games, calendar: calendar).map(\.id) == selected.map(\.id))
        #expect(NFLLeagueCalendar.games(on: date(30), from: games, calendar: calendar).map(\.id) == selected.map(\.id))
    }
    @Test func officialWeekRetainsRescheduledGameAndSeparatesPostseason() {
        let games = [game("thursday", day: 26, week: 13), game("rescheduled", day: 32, week: 13),
                     game("playoff", day: 29, week: 13, phase: 3)]
        #expect(NFLLeagueCalendar.games(on: date(29), from: games, calendar: calendar).map(\.id) == ["thursday", "rescheduled"])
        #expect(NFLLeagueCalendar.games(on: date(10), from: games, calendar: calendar).isEmpty)
    }
}
