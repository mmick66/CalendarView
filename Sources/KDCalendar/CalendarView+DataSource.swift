/*
 * CalendarView+DataSource.swift
 * Created by Michael Michailidis on 24/10/2017.
 * http://blog.karmadust.com/
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
 * THE SOFTWARE.
 *
 */

import UIKit

extension CalendarView: UICollectionViewDataSource {

    /// One section per month of the data source's range.
    public func numberOfSections(in collectionView: UICollectionView) -> Int {
        snapshot.grid?.numberOfSections ?? 0
    }

    /// Seven columns by six rows of days in every month.
    public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        MonthGrid.cellsPerMonth
    }

    /// A ``CalendarDayCell`` configured for the day at `indexPath`, its events and its style.
    public func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath)
        -> UICollectionViewCell
    {
        let dayCell =
            collectionView.dequeueReusableCell(withReuseIdentifier: cellReuseIdentifier, for: indexPath)
            as! CalendarDayCell

        var configuration = DayCellConfiguration(style: style)
        switch snapshot.grid?.content(at: indexPath) {
        case .day(let date, let dayOfMonth):
            let isToday = indexPath == snapshot.today
            let eventsCount = snapshot.eventIndex.count(at: indexPath)
            configuration.style = style(for: date)
            configuration.day = dayOfMonth
            configuration.date = date
            configuration.isOutOfRange = isOutOfRange(indexPath)
            // Asks the delegate, once for this cell, whether it lets the day be selected.
            configuration.isSelectable = isSelectable(date)
            configuration.isToday = isToday
            configuration.isWeekend = marksWeekends && layoutCalendar.isDateInWeekend(date)
            configuration.eventsCount = eventsCount
            configuration.accessibilityLabel = accessibilityLabel(for: date, isToday: isToday, eventsCount: eventsCount)
        case .leading(let dayOfMonth) where style.showAdjacentDays,
            .trailing(let dayOfMonth) where style.showAdjacentDays:
            configuration.day = dayOfMonth
            configuration.isAdjacent = true
        case .leading, .trailing, .empty:
            configuration.isHidden = true
        case nil:
            break
        }
        dayCell.configuration = configuration

        return dayCell
    }

    /// The style of `date`, a day of the grid: the delegate's, or the calendar's when it has none.
    func style(for date: Date) -> Style {
        delegate?.calendar(self, styleForDate: date) ?? style
    }

    /// Asks the delegate again for the style of each day on screen, and restyles the days whose
    /// answer changed.
    ///
    /// A cell takes its day's style when it is configured, so a delegate whose answer changes
    /// is otherwise heard only at the next ``reloadData()`` or when the cell comes on screen
    /// again. ``KDCalendarView`` calls this on each update, since its
    /// ``KDCalendarView/styleForDate(_:)`` closure may have captured new state. Each call asks
    /// the delegate once and compares two styles for each day cell laid out, and redraws only
    /// the cells whose style changed.
    func refreshDayStyles() {
        for case let cell as CalendarDayCell in collectionView.visibleCells {
            guard let day = cell.configuration.date else { continue }
            let dayStyle = style(for: day)
            if cell.configuration.style != dayStyle {
                cell.configuration.style = dayStyle
            }
        }
    }

    /// What VoiceOver reads for a day: its full date, then "Today" and the number of events where
    /// they apply.
    ///
    /// The date is formatted in ``Style/locale``. The words after it are in the same language
    /// when the library is localized in it, and in the app's language otherwise.
    func accessibilityLabel(for date: Date, isToday: Bool, eventsCount: Int) -> String {
        let bundle = formatters.stringsBundle
        let locale = formatters.stringsLocale
        var parts = [formatters.accessibility.string(from: date)]
        if isToday {
            parts.append(
                String(
                    localized: "Today", bundle: bundle, locale: locale, comment: "VoiceOver suffix for the current day")
            )
        }
        if eventsCount > 0 {
            parts.append(
                String(
                    localized: "\(eventsCount) events", bundle: bundle, locale: locale,
                    comment: "VoiceOver suffix with the number of events on a day"))
        }
        return parts.joined(separator: ", ")
    }
}
