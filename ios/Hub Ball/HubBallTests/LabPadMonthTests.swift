import Foundation
import Testing
@testable import Hub_Ball

struct LabPadMonthTests {
    private func calendar(firstWeekday: Int = 1) -> Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "America/New_York")!
        value.firstWeekday = firstWeekday
        return value
    }
    private func date(_ year: Int, _ month: Int, _ day: Int, calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }
    @Test(arguments: [(2026, 8, 31), (2028, 2, 29), (2027, 2, 28), (2026, 12, 31)])
    func completeMonthsContainEveryDateAndWholeWeeks(value: (Int, Int, Int)) {
        let c = calendar()
        let days = LabPadMonth.days(containing: date(value.0, value.1, 15, calendar: c), calendar: c)
        #expect(days.count % 7 == 0)
        #expect(Set(days).count == days.count)
        #expect(c.component(.weekday, from: days[0]) == c.firstWeekday)
        #expect(days.filter { c.component(.month, from: $0) == value.1 }.count == value.2)
    }
    @Test(arguments: [3, 11]) func daylightSavingDoesNotSkipOrRepeatDates(month: Int) {
        let c = calendar()
        let days = LabPadMonth.days(containing: date(2026, month, 15, calendar: c), calendar: c)
        for (previous, next) in zip(days, days.dropFirst()) {
            #expect(c.date(byAdding: .day, value: 1, to: previous) == next)
            #expect(c.startOfDay(for: next) == next)
        }
    }
    @Test func respectsLocaleWeekStartAndCrossYearDates() {
        let c = calendar(firstWeekday: 2)
        let days = LabPadMonth.days(containing: date(2027, 1, 15, calendar: c), calendar: c)
        #expect(days.first == date(2026, 12, 28, calendar: c))
        #expect(c.component(.weekday, from: days[0]) == 2)
        #expect(days.last == date(2027, 1, 31, calendar: c))
    }
}
