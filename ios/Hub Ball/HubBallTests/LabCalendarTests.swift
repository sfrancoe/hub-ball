import Foundation
import Testing
@testable import Hub_Ball

struct LabCalendarTests {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "America/New_York")!
        return value
    }
    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }
    @Test func fourSundayThroughSaturdayWeeksIncludeLeapDay() {
        let weeks = LabCalendarWeek.weeks(containing: date(2024, 2, 28), calendar: calendar)
        #expect(weeks.count == 4)
        #expect(weeks.first?.days.first == date(2024, 2, 25))
        #expect(weeks.last?.days.last == date(2024, 3, 23))
        #expect(weeks.flatMap(\.days).contains(date(2024, 2, 29)))
        #expect(weeks.allSatisfy { $0.days.count == 7 && calendar.component(.weekday, from: $0.days[0]) == 1 && calendar.component(.weekday, from: $0.days[6]) == 7 })
    }
    @Test func previousAndNextWindowsAreContiguousAndAllowHistory() throws {
        let anchor = date(2026, 11, 11)
        let current = LabCalendarWeek.weeks(containing: anchor, calendar: calendar)
        let prior = LabCalendarWeek.weeks(containing: try #require(calendar.date(byAdding: .day, value: -28, to: anchor)), calendar: calendar)
        let next = LabCalendarWeek.weeks(containing: try #require(calendar.date(byAdding: .day, value: 28, to: anchor)), calendar: calendar)
        #expect(current.first?.days.first == date(2026, 11, 8))
        #expect(prior.first?.days.first == date(2026, 10, 11))
        #expect(next.first?.days.first == date(2026, 12, 6))
        #expect(calendar.date(byAdding: .day, value: 1, to: try #require(prior.last?.days.last)) == current.first?.days.first)
        #expect(calendar.date(byAdding: .day, value: 1, to: try #require(current.last?.days.last)) == next.first?.days.first)
    }
    @Test func weeksStayOnLocalMidnightsAcrossDaylightSavingAndYearBoundary() {
        let march = LabCalendarWeek.weeks(containing: date(2024, 3, 10), calendar: calendar).flatMap(\.days)
        #expect(march.count == 28)
        #expect(march.allSatisfy { calendar.component(.hour, from: $0) == 0 })
        #expect(march.contains(date(2024, 3, 10)) && march.contains(date(2024, 3, 11)))
        #expect(date(2024, 3, 11).timeIntervalSince(date(2024, 3, 10)) == 23 * 3600)
        let december = LabCalendarWeek.weeks(containing: date(2024, 12, 31), calendar: calendar)
        #expect(december.first?.days.first == date(2024, 12, 29))
        #expect(december.last?.days.last == date(2025, 1, 25))
    }
    @Test func sparseDenseAndEmptyWeeksKeepTheSameWidth() {
        for width in [CGFloat(280), 378, 768] {
            for occupied in [[true,false,true,false,true,false,true], [true,false,false,false,false,false,false],
                             Array(repeating: true, count: 7), Array(repeating: false, count: 7)] {
                let row = LabCalendarRowMetrics(width: width, occupied: occupied)
                #expect(abs(row.widths.reduce(0,+) + 6 * row.spacing - width) < 0.001)
                #expect(row.widths.allSatisfy { $0 > 0 })
                for (hasGame, cellWidth) in zip(occupied, row.widths) where !hasGame { #expect(cellWidth == 18) }
                let gameWidths = zip(occupied, row.widths).filter(\.0).map(\.1)
                #expect(Set(gameWidths).count <= 1)
            }
        }
    }
    @Test func localDatesAndDoubleheadersPreserveEveryGameInTimeOrder() throws {
        func game(_ id: String, _ timestamp: String) throws -> NBAGame {
            let when = try #require(NBAParse.date(timestamp))
            let side = NBASide(teamID: "2", abbreviation: "BOS", name: "Boston", score: nil, quarters: [])
            return NBAGame(id: id, date: when, home: side, away: side, state: "pre", status: "Scheduled", completed: false, venue: "", broadcast: "")
        }
        let games = try [game("late", "2024-03-10T07:30:00Z"), game("prior", "2024-03-10T04:30:00Z"), game("early", "2024-03-10T05:30:00Z")]
        #expect(LabCalendarWeek.games(on: date(2024, 3, 10), in: games, calendar: calendar).map(\.id) == ["early", "late"])
        #expect(LabCalendarWeek.games(on: date(2024, 3, 9), in: games, calendar: calendar).map(\.id) == ["prior"])
        #expect(LabCalendarWeek.games(on: date(2024, 3, 11), in: games, calendar: calendar).isEmpty)
    }
    @Test(arguments: [LabSport.nba, .nhl]) func sparseWeeksKeepThreeGameCardWidthsAndWidenOffDays(sport: LabSport) {
        for width in [CGFloat(280), 378, 768] {
            let three = LabCalendarRowMetrics(width: width, occupied: [true,false,true,false,true,false,false], sport: sport)
            let two = LabCalendarRowMetrics(width: width, occupied: [true,false,false,false,true,false,false], sport: sport)
            let one = LabCalendarRowMetrics(width: width, occupied: [true,false,false,false,false,false,false], sport: sport)
            #expect(abs(two.widths[0] - three.widths[0]) < 0.001)
            #expect(abs(one.widths[0] - three.widths[0]) < 0.001)
            #expect(two.widths[1] > three.widths[1])
            #expect(one.widths[1] > two.widths[1])
            for row in [one,two,three] { #expect(abs(row.widths.reduce(0,+) + 6 * row.spacing - width) < 0.001) }
        }
    }
    @Test func hockeyGameWidthsStayEqualAcrossTwoThreeAndFourGameWeeks() {
        for width in [CGFloat(280), 378, 768] {
            let rows = (1...4).map { count in
                LabCalendarRowMetrics(width: width, occupied: (0..<7).map { $0 < count }, sport: .nhl, minimumGameColumns: 4)
            }
            for row in rows {
                #expect(abs(row.widths[0] - rows[3].widths[0]) < 0.001)
                #expect(abs(row.widths.reduce(0,+) + 6 * row.spacing - width) < 0.001)
            }
            #expect(rows[0].widths[6] > rows[1].widths[6])
            #expect(rows[1].widths[6] > rows[2].widths[6])
            #expect(rows[2].widths[6] > rows[3].widths[6])
        }
    }
    @Test func footballOffDaysAreWideAndWeeksStillFillTheSameWidth() {
        for width in [CGFloat(280), 378, 768] {
            for occupied in [[true,false,false,false,false,false,false], [true,false,false,true,false,false,false], Array(repeating: false, count: 7)] {
                let row = LabCalendarRowMetrics(width: width, occupied: occupied, sport: .nfl)
                #expect(abs(row.widths.reduce(0,+) + 6 * row.spacing - width) < 0.001)
                #expect(row.widths.allSatisfy { $0 > 18 })
                if occupied[0] { #expect(abs(row.widths[0] - row.widths[1] * 2) < 0.001) }
            }
        }
    }
}
