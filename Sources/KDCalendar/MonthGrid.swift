import Foundation

/// The months a calendar shows, as a 7 × 6 grid per month.
///
/// Pure date arithmetic, built once per data source range and calendar. Every date it hands out is
/// the start of a day in its calendar. That is not always midnight: where a daylight saving change
/// skips midnight, the day, and with it sometimes the month, starts an hour later.
struct MonthGrid {

    /// Cells per month: seven columns, six rows.
    static let cellsPerMonth = 42

    struct Month {
        /// The first day of the month at the start of the day.
        let firstDate: Date
        /// The column of the first day, 0 to 6, which is also its item in the section.
        ///
        /// The cells before it hold the end of the previous month.
        let firstColumn: Int
        /// The number of days in the month, which can differ from the numbers they carry.
        let dayCount: Int
        /// Whether every day of the month lasts 24 hours, so that its days can be counted without
        /// asking the calendar: no daylight saving or other change of the time zone's offset
        /// falls inside it.
        let hasEvenDays: Bool

        /// The number of days from the first day of the month to the day of `date`, a moment of
        /// the month.
        func dayOffset(of date: Date, calendar: Calendar) -> Int? {
            guard hasEvenDays else { return MonthGrid.dayOffset(of: date, from: firstDate, calendar: calendar) }
            return Int((date.timeIntervalSince(firstDate) / MonthGrid.secondsPerDay).rounded(.down))
        }
    }

    static let secondsPerDay: TimeInterval = 24 * 3600

    let calendar: Calendar
    /// The first selectable day, at the start of the day.
    let startDay: Date
    /// The last selectable day, at the start of the day.
    let endDay: Date
    /// The months from the one of `startDay` to the one of `endDay`, at least one.
    let months: [Month]
    /// The end of the last month: the first moment after the grid.
    let lastMonthEnd: Date
    /// The cells of `startDay` and `endDay`.
    private let selectableCells: ClosedRange<IndexPath>

    /// Returns `nil` when the range is empty, when `end` precedes `start`, or when the
    /// calendar cannot resolve the months.
    init?(start: Date, end: Date, calendar: Calendar, firstWeekday: Int) {
        let startDay = calendar.startOfDay(for: start)
        let endDay = calendar.startOfDay(for: end)
        guard startDay <= endDay else { return nil }

        // Each month starts where the one before it ends. Adding months to the first one would
        // carry its time of day along, 01:00 when a daylight saving change skipped its midnight,
        // and counting whole months from there to a month that starts at 00:00 comes up one short.
        var months: [Month] = []
        var monthStart = Self.startOfMonth(containing: startDay, calendar: calendar)
        var monthEnd: Date
        repeat {
            monthEnd = Self.endOfMonth(startingAt: monthStart, calendar: calendar)
            let hasEvenDays = Self.hasEvenDays(from: monthStart, to: monthEnd, in: calendar)
            let dayCount: Int
            if hasEvenDays {
                dayCount = Int(monthEnd.timeIntervalSince(monthStart) / Self.secondsPerDay)
            } else {
                let lastDay = monthEnd.addingTimeInterval(-1)
                guard let lastOffset = Self.dayOffset(of: lastDay, from: monthStart, calendar: calendar) else {
                    return nil
                }
                dayCount = lastOffset + 1
            }
            let weekday = calendar.component(.weekday, from: monthStart)
            let firstColumn = (weekday - firstWeekday + 7) % 7
            months.append(
                Month(firstDate: monthStart, firstColumn: firstColumn, dayCount: dayCount, hasEvenDays: hasEvenDays))
            monthStart = monthEnd
        } while monthEnd <= endDay

        let lastSection = months.count - 1
        guard let startOffset = months[0].dayOffset(of: startDay, calendar: calendar),
            let endOffset = months[lastSection].dayOffset(of: endDay, calendar: calendar)
        else { return nil }
        let firstCell = IndexPath(item: months[0].firstColumn + startOffset, section: 0)
        let lastCell = IndexPath(item: months[lastSection].firstColumn + endOffset, section: lastSection)
        guard firstCell <= lastCell else { return nil }

        self.calendar = calendar
        self.startDay = startDay
        self.endDay = endDay
        self.months = months
        self.lastMonthEnd = monthEnd
        self.selectableCells = firstCell...lastCell
    }

    var numberOfSections: Int { months.count }

    /// The first day of the month in `section`, at the start of the day.
    func firstDayOfMonth(inSection section: Int) -> Date? {
        months.indices.contains(section) ? months[section].firstDate : nil
    }

    /// The cell showing the day that contains `date`, or `nil` outside the displayed months.
    func indexPath(for date: Date) -> IndexPath? {
        guard date >= months[0].firstDate, date < lastMonthEnd else { return nil }
        // The month of `date` is the last one that starts at or before it; `earlier` always does.
        var earlier = 0
        var later = months.count
        while later - earlier > 1 {
            let middle = (earlier + later) / 2
            if months[middle].firstDate <= date {
                earlier = middle
            } else {
                later = middle
            }
        }
        // Each day of the month has the next cell, whatever its number: a calendar can skip or
        // repeat a number, as Samoa skipped 30 December 2011.
        let month = months[earlier]
        guard let offset = month.dayOffset(of: date, calendar: calendar) else { return nil }
        return IndexPath(item: month.firstColumn + offset, section: earlier)
    }

    /// What a cell shows.
    enum Content: Equatable {
        /// A day of the month, at the start of the day, and its number in the month.
        case day(Date, dayOfMonth: Int)
        /// A day of the previous month, in the cells before the first day.
        case leading(dayOfMonth: Int)
        /// A day of the next month, in the cells after the last day.
        case trailing(dayOfMonth: Int)
        /// Nothing: a cell outside the grid, or a day the calendar cannot resolve.
        case empty
    }

    /// What the cell at `indexPath` shows.
    ///
    /// The cells around a month hold the neighbouring months' days, before the first month and
    /// after the last month too.
    func content(at indexPath: IndexPath) -> Content {
        guard months.indices.contains(indexPath.section) else { return .empty }
        let month = months[indexPath.section]
        let offset = indexPath.item - month.firstColumn
        guard let date = calendar.date(byAdding: .day, value: offset, to: month.firstDate) else { return .empty }
        let dayOfMonth = calendar.component(.day, from: date)
        if offset < 0 {
            return .leading(dayOfMonth: dayOfMonth)
        }
        if offset >= month.dayCount {
            return .trailing(dayOfMonth: dayOfMonth)
        }
        // Adding days keeps the time of the first day, which is not the start of every day: a
        // month can start at 01:00, after a skipped midnight, and its other days at 00:00.
        return .day(calendar.startOfDay(for: date), dayOfMonth: dayOfMonth)
    }

    /// The day a cell shows, or `nil` for the empty cells before and after the month.
    func date(at indexPath: IndexPath) -> Date? {
        guard case .day(let date, _) = content(at: indexPath) else { return nil }
        return date
    }

    /// Whether the cell shows no day between `startDay` and `endDay`.
    ///
    /// Cells without a day of their month are out of range. Asks the calendar nothing.
    func isOutOfRange(_ indexPath: IndexPath) -> Bool {
        guard months.indices.contains(indexPath.section) else { return true }
        let month = months[indexPath.section]
        let days = month.firstColumn..<month.firstColumn + month.dayCount
        return !days.contains(indexPath.item) || !selectableCells.contains(indexPath)
    }

    /// Whether `day`, the start of a day, lies between `startDay` and `endDay`.
    func isInRange(_ day: Date) -> Bool {
        startDay <= day && day <= endDay
    }

    /// The days between `startDay` and `endDay` from the day of `range.lowerBound` to the day of
    /// `range.upperBound`, in order.
    ///
    /// Only the days of the grid's own range are walked, so far-off ends cost nothing.
    func days(in range: ClosedRange<Date>) -> [Date] {
        let last = min(calendar.startOfDay(for: range.upperBound), endDay)
        var day = max(calendar.startOfDay(for: range.lowerBound), startDay)
        var days: [Date] = []
        while day <= last {
            days.append(day)
            // Where a DST change skips midnight, adding a day lands after it, so return to the start.
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = calendar.startOfDay(for: next)
        }
        return days
    }

    // MARK: Measuring a month

    // A month is the run of days the calendar gives one month number. Foundation's month interval
    // is only a guess at it: in the Indian lunisolar calendars it can end a day early, and for every
    // day of a month whose day 1 is skipped it gives the month before.

    /// The month of `day`: its era, year, month and whether that is a leap month.
    private static func month(of day: Date, calendar: Calendar) -> DateComponents {
        calendar.dateComponents([.era, .year, .month, .isLeapMonth], from: day)
    }

    /// The start of the day before the day that starts at `day`.
    private static func dayBefore(_ day: Date, calendar: Calendar) -> Date {
        calendar.startOfDay(for: day.addingTimeInterval(-1))
    }

    /// The start of the first day of the month that holds `day`, itself the start of a day.
    private static func startOfMonth(containing day: Date, calendar: Calendar) -> Date {
        let month = Self.month(of: day, calendar: calendar)
        var first = day
        if let guess = calendar.dateInterval(of: .month, for: day)?.start, guess < day,
            Self.month(of: guess, calendar: calendar) == month
        {
            first = guess
        }
        while Self.month(of: dayBefore(first, calendar: calendar), calendar: calendar) == month {
            first = dayBefore(first, calendar: calendar)
        }
        return first
    }

    /// The start of the first day after the month that starts at `first`.
    private static func endOfMonth(startingAt first: Date, calendar: Calendar) -> Date {
        let month = Self.month(of: first, calendar: calendar)
        var end = first
        if let guess = calendar.dateInterval(of: .month, for: first)?.end, guess > first {
            end = guess
        }
        // Forward while `end` is a day of the month, then back while the day before it is not.
        while Self.month(of: end, calendar: calendar) == month,
            let next = calendar.date(byAdding: .day, value: 1, to: end)
        {
            // Where a DST change skips midnight, adding a day lands after it, so return to the start.
            end = calendar.startOfDay(for: next)
        }
        while Self.month(of: dayBefore(end, calendar: calendar), calendar: calendar) != month {
            end = dayBefore(end, calendar: calendar)
        }
        return end
    }

    /// The calendars whose days run from one midnight of the time zone to the next.
    ///
    /// Not the lunisolar ones, whose days Foundation can start elsewhere: the Vikram calendar
    /// starts 9 July 2024 on the 10th.
    private static let calendarsWithMidnightDays: Set<Calendar.Identifier> = [
        .gregorian, .iso8601, .buddhist, .japanese, .republicOfChina, .persian, .indian, .coptic,
        .ethiopicAmeteMihret, .ethiopicAmeteAlem, .islamic, .islamicCivil, .islamicTabular, .islamicUmmAlQura,
    ]

    /// Whether every day from `start` to `end`, both the start of a day, lasts 24 hours.
    ///
    /// It does in a calendar whose days run from midnight to midnight when the time zone's offset
    /// from GMT stays the same between them. The time zone reports every change of its offset,
    /// daylight saving or not, such as Samoa's in 2011.
    private static func hasEvenDays(from start: Date, to end: Date, in calendar: Calendar) -> Bool {
        guard calendarsWithMidnightDays.contains(calendar.identifier),
            end.timeIntervalSince(start).truncatingRemainder(dividingBy: secondsPerDay) == 0
        else { return false }
        guard let change = calendar.timeZone.nextDaylightSavingTimeTransition(after: start) else { return true }
        return change >= end
    }

    /// The number of days from the day that starts at `first` to the day of `date`, asking the
    /// calendar.
    ///
    /// The way to count the days of a month in which they do not all last 24 hours.
    static func dayOffset(of date: Date, from first: Date, calendar: Calendar) -> Int? {
        // Counted to the middle of the day: counting to its start comes up one short when that is
        // 00:00 and `first`, after a skipped midnight, starts at 01:00.
        let middle = calendar.startOfDay(for: date).addingTimeInterval(12 * 3600)
        return calendar.dateComponents([.day], from: first, to: middle).day
    }
}
