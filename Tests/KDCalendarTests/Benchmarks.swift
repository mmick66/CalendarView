import QuartzCore
import SwiftUI
import Testing
import UIKit

@testable import KDCalendar

/// Times the paths a user waits on, each in a real view in a window, and writes the samples to a
/// JSON file.
///
/// Off unless the test runner's environment has `KDCALENDAR_BENCHMARK`, so the normal test run and
/// CI skip it. `scripts/benchmark.sh` builds the tests optimised, sets the variables below with the
/// `TEST_RUNNER_` prefix that `xcodebuild` strips, and reads the file back.
///
/// - `KDCALENDAR_BENCHMARK_OUTPUT`: where to write the samples.
/// - `KDCALENDAR_BENCHMARK_FILTER`: runs only the workloads whose names contain it.
/// - `KDCALENDAR_BENCHMARK_PROFILE` and `KDCALENDAR_BENCHMARK_PROFILE_SECONDS`: repeats the one
///   workload of that name for that long, untimed, for a profiler to attach to. The process id is
///   written to `KDCALENDAR_BENCHMARK_OUTPUT` with `.pid` added once the workload is warm.
@Suite(.serialized, .enabled(if: BenchmarkRunner.isEnabled))
@MainActor
struct BenchmarkTests {

    @Test func benchmarks() throws {
        let runner = BenchmarkRunner()
        let fixture = BenchmarkFixture()
        defer { fixture.window.isHidden = true }

        firstDisplay(runner, fixture)
        for direction in [UICollectionView.ScrollDirection.horizontal, .vertical] {
            for isLargestText in [false, true] {
                paging(runner, fixture, direction: direction, isLargestText: isLargestText)
            }
        }
        selection(runner, fixture)
        assigningEvents(runner, fixture)
        swiftUIUpdates(runner, fixture)
        restyleAndResize(runner, fixture)

        try runner.write(fixture: fixture)
        #expect(runner.results.allSatisfy { $0.errors == 0 }, "every sample did its work")
    }

    // MARK: 1. First display

    /// Creating the view, giving it a style, a data source, a delegate and events, and laying it
    /// out in the window, for ranges of 1, 10 and 100 years, with no events and with 2,000 in the
    /// first year.
    private func firstDisplay(_ runner: BenchmarkRunner, _ fixture: BenchmarkFixture) {
        let ranges = [(1, 2024), (10, 2020), (100, 1950)]
        for (years, firstYear) in ranges {
            for eventCount in [0, 2000] {
                let name = "firstDisplay.\(years)y.events\(eventCount)"
                guard runner.wants(name) else { continue }
                let start = fixture.date(firstYear, 1, 1)
                let end = fixture.date(firstYear + years - 1, 12, 31)
                let events = fixture.events(eventCount, from: start, months: 12, seed: 1)
                runner.measure(name, workUnit: "cells configured", warmup: 3, samples: 20) { clock in
                    let dataSource = BenchmarkDataSource(start: start, end: end)
                    let delegate = BenchmarkDelegate()
                    var created: CountingCalendarView?
                    clock.time {
                        let view = CountingCalendarView(frame: fixture.calendarFrame)
                        view.style = fixture.style
                        view.dataSource = dataSource
                        view.delegate = delegate
                        view.events = events
                        fixture.window.addSubview(view)
                        fixture.settle(view)
                        created = view
                    }
                    guard let view = created else { return .failed }
                    defer { view.removeFromSuperview() }
                    let isCorrect =
                        view.displayDate == start && fixture.showsMonth(view, section: 0)
                        && (fixture.eventDots(view) > 0) == (eventCount > 0)
                    return BenchmarkRunner.Outcome(work: view.cellsConfigured, isCorrect: isCorrect)
                }
            }
        }
    }

    // MARK: 2. Paging

    /// Moving to the next month, over 24 months of a 10-year range with 2,000 events in them.
    ///
    /// `jump` moves a whole page at once and lays it out, as `setDisplayDate(_:animated:)` does: one
    /// sample per page. `steps` moves it in eight steps of the content offset, laying out and
    /// committing each, as the frames of a swipe do, and ends the last with the scroll view's
    /// end-of-deceleration callback: one sample per step, the worst being the worst frame.
    private func paging(
        _ runner: BenchmarkRunner, _ fixture: BenchmarkFixture, direction: UICollectionView.ScrollDirection,
        isLargestText: Bool
    ) {
        let prefix = "paging.\(direction == .horizontal ? "horizontal" : "vertical")\(isLargestText ? ".ax5" : "")"
        guard runner.wants(prefix: prefix) else { return }
        if isLargestText {
            fixture.window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        }
        defer { fixture.window.traitOverrides.remove(UITraitPreferredContentSizeCategory.self) }

        let first = fixture.date(2024, 1, 1)
        let pages = 24
        let events = fixture.events(2000, from: first, months: pages + 1, seed: 2)
        let view = fixture.makeCalendar(
            start: fixture.date(2020, 1, 1), end: fixture.date(2029, 12, 31), events: events, direction: direction)
        defer { view.removeFromSuperview() }
        let notes = ["dayFontPointSize": "\(fixture.dayFontPointSize(view))"]
        let firstSection = view.indexPathForDate(first)!.section

        func reset() {
            view.setDisplayDate(first)
            fixture.settle(view)
        }

        var page = 0
        reset()
        runner.measure(
            "\(prefix).jump", workUnit: "cells configured", warmup: pages, samples: pages * 4, notes: notes
        ) { clock in
            if page == pages {
                reset()
                page = 0
            }
            page += 1
            let month = fixture.month(page, after: first)
            let before = view.cellsConfigured
            clock.time {
                view.setDisplayDate(month)
                fixture.settle(view)
            }
            let isCorrect = view.displayDate == month && fixture.showsMonth(view, section: firstSection + page)
            return BenchmarkRunner.Outcome(work: view.cellsConfigured - before, isCorrect: isCorrect)
        }

        let steps = 8
        var step = 0
        page = 0
        reset()
        runner.measure(
            "\(prefix).steps", workUnit: "cells configured", warmup: steps * pages, samples: steps * pages * 2,
            notes: notes.merging(["stepsPerPage": "\(steps)"]) { $1 }
        ) { clock in
            if step == 0, page == pages {
                reset()
                page = 0
            }
            if step == 0 { page += 1 }
            step += 1
            let section = firstSection + page
            let from = view.flowLayout.contentOffset(forSection: section - 1)
            let to = view.flowLayout.contentOffset(forSection: section)
            let fraction = CGFloat(step) / CGFloat(steps)
            let offset = CGPoint(x: from.x + (to.x - from.x) * fraction, y: from.y + (to.y - from.y) * fraction)
            let isLastStep = step == steps
            let before = view.cellsConfigured
            clock.time {
                view.collectionView.contentOffset = offset
                fixture.settle(view)
                if isLastStep {
                    view.scrollViewDidEndDecelerating(view.collectionView)
                    fixture.settle(view)
                }
            }
            // The scroll view rounds its offset to the pixel.
            let reached = view.collectionView.contentOffset
            var isCorrect = abs(reached.x - offset.x) <= 1 && abs(reached.y - offset.y) <= 1
            if isLastStep {
                step = 0
                isCorrect =
                    isCorrect && view.displayDate == fixture.month(page, after: first)
                    && fixture.showsMonth(view, section: section)
            }
            return BenchmarkRunner.Outcome(work: view.cellsConfigured - before, isCorrect: isCorrect)
        }
    }

    // MARK: 3. Selection

    /// Taps on days, through the collection view's selection callbacks as UIKit calls them, in each
    /// selection mode, with the layout and commit that follow.
    private func selection(_ runner: BenchmarkRunner, _ fixture: BenchmarkFixture) {
        guard runner.wants(prefix: "selection") else { return }
        let january = fixture.date(2024, 1, 1)
        let february = fixture.date(2024, 2, 1)
        let view = fixture.makeCalendar(
            start: fixture.date(2020, 1, 1), end: fixture.date(2029, 12, 31),
            events: fixture.events(2000, from: january, months: 25, seed: 3))
        defer { view.removeFromSuperview() }

        /// Shows `month` and `selected` in `mode`, untimed.
        func prepare(_ mode: CalendarView.SelectionMode, month: Date, selected: [Date] = []) {
            view.selectionMode = mode
            view.clearAllSelectedDates()
            for day in selected {
                view.setDisplayDate(day)
                fixture.tap(view, day)
            }
            view.setDisplayDate(month)
            fixture.settle(view)
        }

        /// Times one tap on `day` and checks the selection it leaves.
        func measureTap(
            _ name: String, _ mode: CalendarView.SelectionMode, month: Date, selected: [Date] = [], day: Date,
            expected: [Date]
        ) {
            runner.measure(name, workUnit: "days selected or deselected", warmup: 3, samples: 40) { clock in
                prepare(mode, month: month, selected: selected)
                let before = Set(view.selectedDates)
                clock.time { fixture.tap(view, day) }
                let after = Set(view.selectedDates)
                return BenchmarkRunner.Outcome(
                    work: before.symmetricDifference(after).count, isCorrect: view.selectedDates == expected)
            }
        }

        let day10 = fixture.date(2024, 1, 10)
        let day17 = fixture.date(2024, 1, 17)
        let rangeStart = fixture.date(2024, 1, 25)
        let rangeEnd = fixture.date(2024, 2, 5)
        let range = (0...11).map { fixture.utc.date(byAdding: .day, value: $0, to: rangeStart)! }

        measureTap(
            "selection.single.replace", .single, month: january, selected: [day10], day: day17, expected: [day17])
        measureTap("selection.multiple.select", .multiple, month: january, day: day10, expected: [day10])
        measureTap(
            "selection.multiple.deselect", .multiple, month: january, selected: [day10], day: day10, expected: [])
        measureTap("selection.range.start", .range, month: january, day: rangeStart, expected: [rangeStart])
        measureTap(
            "selection.range.acrossMonths", .range, month: february, selected: [rangeStart], day: rangeEnd,
            expected: range)
        measureTap(
            "selection.range.clear", .range, month: february, selected: [rangeStart, rangeEnd], day: rangeEnd,
            expected: [])
    }

    // MARK: 4. Events

    /// Assigning a new list of events to a view on screen, 2,000 and 20,000 of them over its
    /// 10-year range, alternating between two lists so that each assignment changes them.
    private func assigningEvents(_ runner: BenchmarkRunner, _ fixture: BenchmarkFixture) {
        let start = fixture.date(2020, 1, 1)
        for count in [2000, 20000] {
            let name = "events.assign\(count)"
            guard runner.wants(name) else { continue }
            let lists = [1, 2].map { fixture.events(count, from: start, months: 120, seed: UInt64(10 + $0)) }
            let view = fixture.makeCalendar(start: start, end: fixture.date(2029, 12, 31), events: [])
            view.setDisplayDate(fixture.date(2024, 1, 1))
            fixture.settle(view)
            var next = 0
            runner.measure(name, workUnit: "cells configured", warmup: 2, samples: count > 2000 ? 15 : 30) { clock in
                let events = lists[next]
                next = 1 - next
                let before = view.cellsConfigured
                clock.time {
                    view.events = events
                    fixture.settle(view)
                }
                let isCorrect = view.events.count == count && fixture.eventDots(view) > 0
                return BenchmarkRunner.Outcome(work: view.cellsConfigured - before, isCorrect: isCorrect)
            }
            view.removeFromSuperview()
        }
    }

    // MARK: 5. SwiftUI

    /// One update of a hosted ``KDCalendarView`` with `canSelect` and `styleForDate` closures: a
    /// new body with the same values, and one whose selection binding holds another day.
    private func swiftUIUpdates(_ runner: BenchmarkRunner, _ fixture: BenchmarkFixture) {
        guard runner.wants(prefix: "swiftUI") else { return }
        let range = fixture.date(2020, 1, 1)...fixture.date(2029, 12, 31)
        let events = fixture.events(2000, from: fixture.date(2024, 1, 1), months: 25, seed: 4)
        let counter = ClosureCounter()
        let box = SelectionBox()
        let days = [fixture.date(2024, 1, 10), fixture.date(2024, 1, 17)]

        func body() -> HostedCalendar {
            HostedCalendar(
                range: range, selection: box.binding, style: fixture.style, events: events,
                size: fixture.calendarFrame.size, counter: counter)
        }

        let host = UIHostingController(rootView: body())
        fixture.window.rootViewController = host
        host.view.frame = fixture.window.bounds
        defer { fixture.window.rootViewController = nil }
        host.view.layoutIfNeeded()
        guard let calendar = fixture.calendarView(in: host.view) else {
            Issue.record("no calendar view hosted")
            return
        }
        calendar.setDisplayDate(days[0])
        fixture.settle(host.view)

        for changesSelection in [false, true] {
            var next = 0
            let name = "swiftUI.update.\(changesSelection ? "selectionChanged" : "unchanged")"
            runner.measure(name, workUnit: "closure calls", warmup: 5, samples: 60) { clock in
                if changesSelection {
                    box.dates = [days[next]]
                    next = 1 - next
                }
                let before = counter.calls
                let styleCallsBefore = counter.styleCalls
                clock.time {
                    host.rootView = body()
                    fixture.settle(host.view)
                }
                let isCorrect = calendar.selectedDates == box.dates && counter.styleCalls > styleCallsBefore
                return BenchmarkRunner.Outcome(work: counter.calls - before, isCorrect: isCorrect)
            }
        }
    }

    // MARK: 6. Restyle and resize

    /// Assigning another style to a view on screen, and changing its size between portrait and
    /// landscape as a rotation does.
    private func restyleAndResize(_ runner: BenchmarkRunner, _ fixture: BenchmarkFixture) {
        guard runner.wants(prefix: "restyle") || runner.wants(prefix: "resize") else { return }
        let month = fixture.date(2024, 1, 1)
        let view = fixture.makeCalendar(
            start: fixture.date(2020, 1, 1), end: fixture.date(2029, 12, 31),
            events: fixture.events(2000, from: month, months: 25, seed: 5))
        defer { view.removeFromSuperview() }
        view.setDisplayDate(month)
        fixture.settle(view)
        let section = view.indexPathForDate(month)!.section

        var other = fixture.style
        other.cellSelectedColor = .systemOrange
        other.cellTextColorWeekend = .systemRed
        other.cellColorToday = .systemBlue
        let styles = [other, fixture.style]
        var next = 0
        runner.measure("restyle", workUnit: "cells configured", warmup: 4, samples: 40) { clock in
            let style = styles[next]
            next = 1 - next
            let before = view.cellsConfigured
            clock.time {
                view.style = style
                fixture.settle(view)
            }
            let isCorrect = view.style == style && fixture.showsMonth(view, section: section)
            return BenchmarkRunner.Outcome(work: view.cellsConfigured - before, isCorrect: isCorrect)
        }

        let frames = [fixture.rotatedFrame, fixture.calendarFrame]
        next = 0
        runner.measure("resize.rotation", workUnit: "cells laid out at the new size", warmup: 4, samples: 40) {
            clock in
            let frame = frames[next]
            next = 1 - next
            clock.time {
                view.frame = frame
                fixture.settle(view)
            }
            let itemSize = view.flowLayout.itemSize
            let resized = view.collectionView.visibleCells.filter { $0.bounds.size == itemSize }.count
            let isCorrect =
                view.bounds.size == frame.size && view.displayDate == month
                && fixture.showsMonth(view, section: section)
            return BenchmarkRunner.Outcome(work: resized, isCorrect: isCorrect)
        }
    }
}

// MARK: - Runner

/// Runs the workloads, keeps their samples and writes them out.
@MainActor
final class BenchmarkRunner {

    nonisolated static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["KDCALENDAR_BENCHMARK"] != nil
    }

    /// What one sample did: how much work, and whether it left the view as expected.
    struct Outcome {
        var work: Int
        var isCorrect: Bool

        static let failed = Outcome(work: 0, isCorrect: false)
    }

    /// The samples of one workload, in milliseconds, with the work each did.
    struct Result: Encodable {
        let name: String
        let workUnit: String
        let warmup: Int
        var samples: [Double] = []
        var work: [Int] = []
        var errors = 0
        let notes: [String: String]
    }

    /// Times the part of a sample that the workload puts inside ``time(_:)``.
    final class Clock {
        fileprivate(set) var milliseconds: Double?

        /// Runs `body` and keeps how long it took.
        ///
        /// Not inlined, so that a profile can find the timed region under this frame.
        @inline(never)
        func time(_ body: () -> Void) {
            let start = DispatchTime.now().uptimeNanoseconds
            body()
            milliseconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        }
    }

    private(set) var results: [Result] = []
    private let environment = ProcessInfo.processInfo.environment

    private var filter: String? { environment["KDCALENDAR_BENCHMARK_FILTER"].flatMap { $0.isEmpty ? nil : $0 } }
    private var profiledWorkload: String? { environment["KDCALENDAR_BENCHMARK_PROFILE"] }
    private var outputPath: String? { environment["KDCALENDAR_BENCHMARK_OUTPUT"] }

    /// Whether the workload `name` runs.
    func wants(_ name: String) -> Bool {
        if let profiledWorkload { return name == profiledWorkload }
        return filter.map { name.contains($0) } ?? true
    }

    /// Whether any workload whose name starts with `prefix` runs, so that its set-up is needed.
    func wants(prefix: String) -> Bool {
        if let profiledWorkload { return profiledWorkload.hasPrefix(prefix) }
        return filter.map { prefix.contains($0) || $0.hasPrefix(prefix) } ?? true
    }

    /// Runs `iteration` `warmup` times, then `samples` times keeping the time it measured.
    ///
    /// Each run has its own autorelease pool, so that objects it leaves behind are freed outside
    /// the timed region. In profile mode the runs after the warm-up are untimed and go on until
    /// the time is up.
    func measure(
        _ name: String, workUnit: String, warmup: Int, samples: Int, notes: [String: String] = [:],
        _ iteration: (Clock) -> Outcome
    ) {
        guard wants(name) else { return }
        for _ in 0..<warmup {
            autoreleasepool { _ = iteration(Clock()) }
        }
        if profiledWorkload != nil {
            profile(iteration)
            return
        }
        var result = Result(name: name, workUnit: workUnit, warmup: warmup, notes: notes)
        for _ in 0..<samples {
            autoreleasepool {
                let clock = Clock()
                let outcome = iteration(clock)
                guard let milliseconds = clock.milliseconds else {
                    result.errors += 1
                    return
                }
                result.samples.append(milliseconds)
                result.work.append(outcome.work)
                if !outcome.isCorrect { result.errors += 1 }
            }
        }
        results.append(result)
        let sorted = result.samples.sorted()
        let work = result.work.sorted()
        print(
            "KDBENCH \(name): median \(sorted.isEmpty ? 0 : sorted[sorted.count / 2]) ms, "
                + "min \(sorted.first ?? 0), max \(sorted.last ?? 0), n \(sorted.count), "
                + "work \(work.isEmpty ? 0 : work[work.count / 2]) \(workUnit), errors \(result.errors)")
    }

    /// Repeats `iteration` for the requested time once the process id is out for the profiler.
    private func profile(_ iteration: (Clock) -> Outcome) {
        let seconds = Double(environment["KDCALENDAR_BENCHMARK_PROFILE_SECONDS"] ?? "") ?? 10
        if let outputPath {
            try? "\(ProcessInfo.processInfo.processIdentifier)".write(
                toFile: outputPath + ".pid", atomically: true, encoding: .utf8)
        }
        let deadline = Date().addingTimeInterval(seconds)
        var iterations = 0
        while Date() < deadline {
            autoreleasepool { _ = iteration(Clock()) }
            iterations += 1
        }
        print("KDBENCH profiled \(profiledWorkload ?? "") for \(seconds) s, \(iterations) iterations")
    }

    /// Writes the results and what they ran on to `KDCALENDAR_BENCHMARK_OUTPUT`.
    func write(fixture: BenchmarkFixture) throws {
        guard profiledWorkload == nil, let outputPath else { return }
        struct Run: Encodable {
            let device: String
            let model: String
            let systemVersion: String
            let isOptimized: Bool
            let screen: [String: Double]
            let calendarFrame: [String: Double]
            let workloads: [Result]
        }
        let environment = ProcessInfo.processInfo.environment
        let screen = fixture.window.screen
        let run = Run(
            device: environment["SIMULATOR_DEVICE_NAME"] ?? UIDevice.current.name,
            model: environment["SIMULATOR_MODEL_IDENTIFIER"] ?? UIDevice.current.model,
            systemVersion: UIDevice.current.systemVersion,
            // Whether this module was compiled with optimisation; the script checks the library's flags.
            isOptimized: !_isDebugAssertConfiguration(),
            screen: [
                "width": screen.bounds.width, "height": screen.bounds.height, "scale": screen.scale,
                "maximumFramesPerSecond": Double(screen.maximumFramesPerSecond),
            ],
            calendarFrame: ["width": fixture.calendarFrame.width, "height": fixture.calendarFrame.height],
            workloads: results)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(run).write(to: URL(fileURLWithPath: outputPath))
    }
}

// MARK: - Fixture

/// The window, the calendar's frame for the device and the inputs the workloads share.
@MainActor
final class BenchmarkFixture {
    let window: UIWindow
    /// The calendar's frame, as the demo app lays it out: the screen's width less 16 points each
    /// side, and 1.1 times as tall as it is wide.
    let calendarFrame: CGRect
    /// The calendar's frame after the device turns: the same margins on the screen's height, and
    /// no taller than the screen's width allows.
    let rotatedFrame: CGRect
    let utc: Calendar
    let style: CalendarView.Style

    init() {
        window = UIWindow()
        window.frame = window.screen.bounds
        window.isHidden = false
        let screen = window.screen.bounds.size
        let portrait = min(screen.width, screen.height) - 32
        let landscape = max(screen.width, screen.height) - 32
        calendarFrame = CGRect(x: 16, y: 16, width: portrait, height: portrait * 1.1)
        rotatedFrame = CGRect(x: 16, y: 16, width: landscape, height: min(landscape * 1.1, portrait))

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        self.utc = utc
        var style = CalendarView.Style()
        style.calendar = utc
        style.locale = Locale(identifier: "en_US")
        style.firstWeekday = .monday
        self.style = style
    }

    func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        utc.date(from: DateComponents(year: year, month: month, day: day))!
    }

    /// The first day of the month `months` after the month starting at `first`.
    func month(_ months: Int, after first: Date) -> Date {
        utc.date(byAdding: .month, value: months, to: first)!
    }

    /// `count` events from 1 hour to 3 days long, starting at random moments, the same for a seed,
    /// in the `months` months from `start`.
    func events(_ count: Int, from start: Date, months: Int, seed: UInt64) -> [CalendarEvent] {
        var state = seed &* 0x9E37_79B9_7F4A_7C15
        func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state >> 11
        }
        let span = month(months, after: start).timeIntervalSince(start)
        return (0..<count).map { index in
            let eventStart = start.addingTimeInterval(Double(next()) / Double(1 << 53) * span)
            let hours = Double(1 + next() % 72)
            return CalendarEvent(
                title: "Event \(index)", startDate: eventStart, endDate: eventStart.addingTimeInterval(hours * 3600))
        }
    }

    /// A calendar laid out in the window with a data source from `start` to `end`, a delegate and
    /// `events`, both kept alive by the view's ``CountingCalendarView/retained``.
    func makeCalendar(
        start: Date, end: Date, events: [CalendarEvent], direction: UICollectionView.ScrollDirection = .horizontal
    ) -> CountingCalendarView {
        let view = CountingCalendarView(frame: calendarFrame)
        let dataSource = BenchmarkDataSource(start: start, end: end)
        let delegate = BenchmarkDelegate()
        view.retained = [dataSource, delegate]
        view.style = style
        view.direction = direction
        view.dataSource = dataSource
        view.delegate = delegate
        view.events = events
        window.addSubview(view)
        settle(view)
        return view
    }

    /// Lays `view` out and commits the frame, as the run loop does at the end of an event.
    func settle(_ view: UIView) {
        view.layoutIfNeeded()
        CATransaction.flush()
    }

    /// Taps the cell of `day`, which must be on screen, as UIKit does: asks whether it may select
    /// or deselect it, does, and reports it.
    func tap(_ view: CalendarView, _ day: Date) {
        let collectionView = view.collectionView
        guard let indexPath = view.indexPathForDate(day) else { return }
        if collectionView.indexPathsForSelectedItems?.contains(indexPath) == true {
            guard view.collectionView(collectionView, shouldDeselectItemAt: indexPath) else { return }
            collectionView.deselectItem(at: indexPath, animated: false)
            view.collectionView(collectionView, didDeselectItemAt: indexPath)
        } else {
            guard view.collectionView(collectionView, shouldSelectItemAt: indexPath) else { return }
            collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
            view.collectionView(collectionView, didSelectItemAt: indexPath)
        }
        settle(view)
    }

    /// Whether the collection view shows all 42 cells of `section`.
    ///
    /// It may show a sliver of a neighbouring month too: the scroll view rounds its offset to the
    /// pixel, and a page whose length is not a whole number of pixels then overlaps the next one.
    func showsMonth(_ view: CalendarView, section: Int) -> Bool {
        let visible = Set(view.collectionView.indexPathsForVisibleItems)
        return (0..<MonthGrid.cellsPerMonth).allSatisfy { visible.contains(IndexPath(item: $0, section: section)) }
    }

    /// The number of events on the cells on screen.
    func eventDots(_ view: CalendarView) -> Int {
        view.collectionView.visibleCells.compactMap { ($0 as? CalendarDayCell)?.configuration.eventsCount }
            .reduce(0, +)
    }

    /// The point size of a day number on screen, after the cell fitted it.
    func dayFontPointSize(_ view: CalendarView) -> CGFloat {
        view.collectionView.visibleCells.compactMap { ($0 as? CalendarDayCell)?.textLabel.font.pointSize }.max() ?? 0
    }

    func calendarView(in view: UIView) -> CalendarView? {
        if let calendar = view as? CalendarView { return calendar }
        for subview in view.subviews {
            if let calendar = calendarView(in: subview) { return calendar }
        }
        return nil
    }
}

/// A calendar view that counts the cells it configures.
final class CountingCalendarView: CalendarView {
    var cellsConfigured = 0
    /// The data source and the delegate, which the view holds weakly.
    var retained: [AnyObject] = []

    override func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath)
        -> UICollectionViewCell
    {
        cellsConfigured += 1
        return super.collectionView(collectionView, cellForItemAt: indexPath)
    }
}

final class BenchmarkDataSource: CalendarViewDataSource {
    let start: Date
    let end: Date
    init(start: Date, end: Date) {
        self.start = start
        self.end = end
    }
    func startDate() -> Date { start }
    func endDate() -> Date { end }
}

/// A delegate that allows every day and keeps the calendar's style, as most apps' do, by answering
/// rather than by leaving the questions to the protocol's defaults.
final class BenchmarkDelegate: CalendarViewDelegate {
    func calendar(_ calendar: CalendarView, didScrollToMonth date: Date) {}
    func calendar(_ calendar: CalendarView, didSelectDate date: Date, withEvents events: [CalendarEvent]) {}
    func calendar(_ calendar: CalendarView, canSelectDate date: Date) -> Bool { true }
    func calendar(_ calendar: CalendarView, styleForDate date: Date) -> CalendarView.Style? { nil }
}

/// Counts the calls to the SwiftUI view's closures.
final class ClosureCounter {
    var calls = 0
    var styleCalls = 0
}

/// The state behind the SwiftUI view's selection binding.
///
/// Unchecked because only the main thread touches it: the benchmark, and SwiftUI's view updates.
final class SelectionBox: @unchecked Sendable {
    var dates: [Date] = []
    var binding: Binding<[Date]> {
        Binding(get: { self.dates }, set: { self.dates = $0 })
    }
}

/// A parent view whose body makes a ``KDCalendarView`` with both closures, as an app's would.
struct HostedCalendar: View {
    let range: ClosedRange<Date>
    let selection: Binding<[Date]>
    let style: CalendarView.Style
    let events: [CalendarEvent]
    let size: CGSize
    let counter: ClosureCounter

    var body: some View {
        KDCalendarView(range: range, selection: selection)
            .calendarStyle(style)
            .events(events)
            .canSelect { _ in
                counter.calls += 1
                return true
            }
            .styleForDate { _ in
                counter.calls += 1
                counter.styleCalls += 1
                return nil
            }
            .frame(width: size.width, height: size.height)
    }
}
