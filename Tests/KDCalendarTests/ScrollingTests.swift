import Testing
import UIKit

@testable import KDCalendar

/// Scrolling, vertical paging, long press, right-to-left layout, appearance changes and the
/// archived-view path.
///
/// UIKit does not run scroll animations in a test process, so the tests move the content
/// offset and deliver the scroll view callbacks themselves, as UIKit would.
@Suite(.serialized)
@MainActor
struct ScrollingTests: CalendarFixture {

    static let window = makeWindow()
    let retained = Retained()

    init() {
        Self.resetWindow()
    }

    /// A long press whose state and location the test controls.
    final class FakeLongPress: UILongPressGestureRecognizer {
        var fakeState: UIGestureRecognizer.State = .began
        var point = CGPoint.zero
        override var state: UIGestureRecognizer.State {
            get { fakeState }
            set { fakeState = newValue }
        }
        override func location(in view: UIView?) -> CGPoint { point }
    }

    /// Finishes an animated scroll the way UIKit does: the offset lands and the callback fires.
    private func finishAnimation(_ view: CalendarView, at offset: CGPoint) {
        view.collectionView.contentOffset = offset
        view.scrollViewDidEndScrollingAnimation(view.collectionView)
        view.layoutIfNeeded()
    }

    // MARK: Animated scrolling

    @Test func anAnimatedScrollReportsTheMonthWhenItSettles() {
        let view = makeCalendar(start: date(2024, 1, 15), end: date(2024, 3, 10))
        #expect(delegate(of: view).scrolledTo == [date(2024, 1, 1)])
        view.setDisplayDate(date(2024, 2, 10), animated: true)
        #expect(view.displayDate == date(2024, 2, 1), "the header changes at once")
        #expect(delegate(of: view).scrolledTo == [date(2024, 1, 1)], "the delegate waits for the animation")
        #expect(view.animationTargetMonth == date(2024, 2, 1))
        finishAnimation(view, at: CGPoint(x: view.collectionView.bounds.width, y: 0))
        #expect(delegate(of: view).scrolledTo == [date(2024, 1, 1), date(2024, 2, 1)])
        #expect(view.animationTargetMonth == nil)
        #expect(view.collectionView.contentOffset.x == view.collectionView.bounds.width)
        #expect(cell(view, IndexPath(item: 3, section: 1))?.configuration.day == 1)
    }

    @Test func rapidNextMonthTapsEndOnTheLastTargetWithoutSnappingBack() {
        // Issue #133: the interrupted animation used to report the old month.
        let view = makeCalendar(start: date(2024, 1, 15), end: date(2024, 4, 10))
        let width = view.collectionView.bounds.width
        view.goToNextMonth()
        // The second tap interrupts the first animation at its current offset; UIKit reports the
        // end of the interrupted animation before starting the next one.
        view.collectionView.contentOffset = CGPoint(x: width * 0.3, y: 0)
        view.goToNextMonth()
        view.scrollViewDidEndScrollingAnimation(view.collectionView)
        #expect(view.displayDate == date(2024, 3, 1), "an interrupted animation does not report")
        view.collectionView.contentOffset = CGPoint(x: width * 1.4, y: 0)
        view.goToNextMonth()
        view.scrollViewDidEndScrollingAnimation(view.collectionView)
        finishAnimation(view, at: CGPoint(x: 3 * width, y: 0))
        #expect(view.displayDate == date(2024, 4, 1))
        #expect(view.headerView.monthLabel.text == "April 2024")
        #expect(delegate(of: view).scrolledTo.last == date(2024, 4, 1))
        #expect(!delegate(of: view).scrolledTo.dropFirst().contains(date(2024, 1, 1)), "no snap back to January")
        #expect(view.collectionView.contentOffset.x == 3 * view.collectionView.bounds.width)
    }

    @Test func aDragThatEndsOnAnotherPageReportsThatMonth() {
        let view = makeCalendar(start: date(2024, 1, 15), end: date(2024, 3, 10))
        view.setDisplayDate(date(2024, 3, 1), animated: true)
        // The user grabs the view mid-animation and lets it settle on February.
        view.collectionView(view.collectionView, shouldSelectItemAt: IndexPath(item: 0, section: 0))
        view.scrollViewWillBeginDragging(view.collectionView)
        #expect(view.animationTargetMonth == nil, "a drag cancels the animation's target")
        view.collectionView.contentOffset = CGPoint(x: view.collectionView.bounds.width, y: 0)
        view.scrollViewDidEndDecelerating(view.collectionView)
        #expect(view.displayDate == date(2024, 2, 1))
        #expect(delegate(of: view).scrolledTo.last == date(2024, 2, 1))
        // A stale animation end at another offset is ignored once a newer target is set.
        view.setDisplayDate(date(2024, 3, 1), animated: true)
        view.collectionView.contentOffset = CGPoint(x: 0, y: 0)
        view.scrollViewDidEndScrollingAnimation(view.collectionView)
        #expect(view.displayDate == date(2024, 3, 1))
        #expect(delegate(of: view).scrolledTo.last == date(2024, 2, 1), "the stale callback is ignored")
        finishAnimation(view, at: CGPoint(x: 2 * view.collectionView.bounds.width, y: 0))
        #expect(delegate(of: view).scrolledTo.last == date(2024, 3, 1))
    }

    @Test func aDragReleasedOnAPageBoundaryReportsThatMonth() {
        let view = makeCalendar(start: date(2024, 1, 15), end: date(2024, 3, 10))
        view.scrollViewWillBeginDragging(view.collectionView)
        view.collectionView.contentOffset = CGPoint(x: view.collectionView.bounds.width, y: 0)
        // Released exactly on February's page: UIKit does not decelerate, so no other callback follows.
        view.scrollViewDidEndDragging(view.collectionView, willDecelerate: false)
        #expect(view.displayDate == date(2024, 2, 1))
        #expect(view.headerView.monthLabel.text == "February 2024")
        #expect(delegate(of: view).scrolledTo == [date(2024, 1, 1), date(2024, 2, 1)])

        // A drag that will decelerate waits for the deceleration to end.
        view.scrollViewWillBeginDragging(view.collectionView)
        view.collectionView.contentOffset = CGPoint(x: 1.6 * view.collectionView.bounds.width, y: 0)
        view.scrollViewDidEndDragging(view.collectionView, willDecelerate: true)
        #expect(view.displayDate == date(2024, 2, 1))
        view.collectionView.contentOffset = CGPoint(x: 2 * view.collectionView.bounds.width, y: 0)
        view.scrollViewDidEndDecelerating(view.collectionView)
        #expect(delegate(of: view).scrolledTo == [date(2024, 1, 1), date(2024, 2, 1), date(2024, 3, 1)])
    }

    @Test func anAnimatedScrollBeforeTheFirstLayoutReportsTheMonth() {
        // SwiftUI sets the month during its update, before the view has a size. The offset does
        // not move, so UIKit never reports the end of an animation.
        // The same order as KDCalendarView: data source and delegate first, then the style.
        let view = CalendarView(frame: .zero)
        let dataSource = FixedDataSource(start: date(2024, 1, 15), end: date(2024, 3, 10))
        let delegate = RecordingDelegate()
        retained.objects.append(dataSource)
        retained.objects.append(delegate)
        view.dataSource = dataSource
        view.delegate = delegate
        var style = CalendarView.Style()
        style.calendar = utc
        view.style = style
        view.setDisplayDate(date(2024, 2, 10), animated: true)
        #expect(view.animationTargetMonth == nil, "no animation is waited for")
        view.frame = CGRect(x: 0, y: 0, width: 350, height: 420)
        Self.window.addSubview(view)
        view.layoutIfNeeded()
        #expect(delegate.scrolledTo == [date(2024, 2, 1)])
        #expect(view.displayDate == date(2024, 2, 1))
        #expect(view.collectionView.contentOffset.x == view.collectionView.bounds.width)
    }

    @Test func anAnimatedScrollToTheMonthOnScreenDoesNotWait() {
        let view = makeCalendar(start: date(2024, 1, 15), end: date(2024, 3, 10))
        view.setDisplayDate(date(2024, 2, 10))
        view.setDisplayDate(date(2024, 2, 20), animated: true)
        #expect(view.animationTargetMonth == nil, "the offset does not move, so no callback comes")
        #expect(delegate(of: view).scrolledTo == [date(2024, 1, 1), date(2024, 2, 1)])
        // A drag that ends on another month still reports it.
        view.collectionView.contentOffset = CGPoint(x: 2 * view.collectionView.bounds.width, y: 0)
        view.scrollViewDidEndDecelerating(view.collectionView)
        #expect(delegate(of: view).scrolledTo.last == date(2024, 3, 1))
    }

    // MARK: Vertical paging

    @Test func verticalPagingStacksMonthsAndScrollsOnTheYAxis() {
        let view = makeCalendar(start: date(2024, 1, 15), end: date(2024, 3, 10), direction: .vertical)
        let height = view.collectionView.bounds.height
        #expect(view.scrollViewOffset(for: date(2024, 2, 10)) == CGPoint(x: 0, y: height))
        #expect(view.flowLayout.scrollDirection == .vertical)
        view.setDisplayDate(date(2024, 3, 5))
        view.layoutIfNeeded()
        #expect(view.collectionView.contentOffset == CGPoint(x: 0, y: 2 * height))
        #expect(view.dateFromScrollViewPosition() == date(2024, 3, 1))
        #expect(cell(view, IndexPath(item: 4, section: 2))?.configuration.day == 1)
        let attributes = view.flowLayout.layoutAttributesForItem(at: IndexPath(item: 8, section: 1))
        #expect(attributes?.frame.origin.x == view.flowLayout.itemSize.width)
        #expect(attributes?.frame.origin.y == height + view.flowLayout.itemSize.height)

        view.setDisplayDate(date(2024, 2, 1), animated: true)
        finishAnimation(view, at: CGPoint(x: 0, y: height))
        #expect(delegate(of: view).scrolledTo.last == date(2024, 2, 1))
        #expect(view.dateFromScrollViewPosition() == date(2024, 2, 1))
    }

    @Test(arguments: [UICollectionView.ScrollDirection.horizontal, .vertical])
    func theLayoutMapsSectionsToOffsetsAndBack(direction: UICollectionView.ScrollDirection) {
        let view = makeCalendar(start: date(2024, 1, 15), end: date(2024, 3, 10), direction: direction)
        let layout = view.flowLayout
        let page = view.collectionView.bounds.size
        #expect(layout.itemSize == CGSize(width: page.width / 7, height: page.height / 6))

        let step = direction == .vertical ? CGPoint(x: 0, y: page.height) : CGPoint(x: page.width, y: 0)
        for section in 0..<3 {
            let offset = layout.contentOffset(forSection: section)
            #expect(offset == CGPoint(x: CGFloat(section) * step.x, y: CGFloat(section) * step.y))
            #expect(layout.section(atContentOffset: offset) == section)
        }
        #expect(layout.section(atContentOffset: CGPoint(x: 0.6 * step.x, y: 0.6 * step.y)) == 1, "the nearest page")
        #expect(layout.section(atContentOffset: CGPoint(x: -step.x, y: -step.y)) == 0)
        #expect(layout.section(atContentOffset: CGPoint(x: 9 * step.x, y: 9 * step.y)) == 2)
    }

    @Test func switchingDirectionKeepsTheDisplayedMonth() {
        let view = makeCalendar(start: date(2024, 1, 15), end: date(2024, 3, 10))
        view.setDisplayDate(date(2024, 2, 10))
        view.direction = .vertical
        view.layoutIfNeeded()
        #expect(view.displayDate == date(2024, 2, 1))
        #expect(view.collectionView.contentOffset == CGPoint(x: 0, y: view.collectionView.bounds.height))
        view.direction = .horizontal
        view.layoutIfNeeded()
        #expect(view.collectionView.contentOffset == CGPoint(x: view.collectionView.bounds.width, y: 0))
    }

    /// At some widths a flow of the items wraps six days to a row, which must not leak into the
    /// page geometry: the content stays a whole number of pages and every day of the last page
    /// shows.
    ///
    /// The size is whole pixels at 3x, as Auto Layout makes it, so the content offset is not
    /// rounded off a page.
    @Test(arguments: [UICollectionView.ScrollDirection.horizontal, .vertical])
    func fractionalSizesKeepWholePagesAndEveryCell(direction: UICollectionView.ScrollDirection) {
        let view = makeCalendar(start: date(2024, 1, 15), end: date(2024, 3, 10), direction: direction)
        view.frame.size = CGSize(width: 258 + 1 / 3, height: view.style.headerHeight + 300)
        view.layoutIfNeeded()
        view.setDisplayDate(date(2024, 3, 10))
        view.layoutIfNeeded()

        let page = view.collectionView.bounds.size
        let pages = CGFloat(view.collectionView.numberOfSections)
        let content = view.flowLayout.collectionViewContentSize
        switch direction {
        case .vertical: #expect(content == CGSize(width: page.width, height: pages * page.height))
        default: #expect(content == CGSize(width: pages * page.width, height: page.height))
        }

        let visible = view.collectionView.indexPathsForVisibleItems
        #expect(visible.count == 42)
        #expect(visible.allSatisfy { $0.section == 2 })
        let onPage = view.flowLayout.layoutAttributesForElements(in: view.collectionView.bounds) ?? []
        #expect(Set(onPage.map(\.indexPath)) == Set((0..<42).map { IndexPath(item: $0, section: 2) }))
        for attributes in onPage {
            #expect(view.collectionView.bounds.contains(attributes.center))
        }
    }

    /// A calendar that reaches under the home indicator or a notch pages on whole months: the
    /// safe area adds no room to scroll past the first or the last page.
    @Test(arguments: [UICollectionView.ScrollDirection.horizontal, .vertical])
    func theGridIgnoresTheSafeArea(direction: UICollectionView.ScrollDirection) {
        let controller = UIViewController()
        controller.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 30, bottom: 30, right: 30)
        Self.window.rootViewController = controller
        let view = makeCalendar(start: date(2024, 1, 15), end: date(2024, 3, 10), direction: direction)
        view.removeFromSuperview()
        view.frame = controller.view.bounds
        controller.view.addSubview(view)
        Self.window.layoutIfNeeded()
        #expect(view.collectionView.safeAreaInsets != .zero, "the grid is in the safe area")

        let scrollView = view.collectionView
        #expect(scrollView.adjustedContentInset == .zero)
        let inset = scrollView.adjustedContentInset
        let furthest = CGPoint(
            x: scrollView.contentSize.width - scrollView.bounds.width + inset.right,
            y: scrollView.contentSize.height - scrollView.bounds.height + inset.bottom)
        #expect(furthest == view.flowLayout.contentOffset(forSection: 2), "the last swipe rests on March")
    }

    // MARK: Status bar

    /// Taps the status bar as UIKit handles it: the one scroll view in the window with
    /// `scrollsToTop` on scrolls to its top, if its delegate agrees; with several, none does.
    private func tapStatusBar() {
        func scrollViews(in view: UIView) -> [UIScrollView] {
            view.subviews.flatMap { subview in
                [subview as? UIScrollView].compactMap { $0 } + scrollViews(in: subview)
            }
        }
        let candidates = scrollViews(in: Self.window).filter { $0.scrollsToTop && !$0.isHidden }
        guard candidates.count == 1, let scrollView = candidates.first,
            scrollView.delegate?.scrollViewShouldScrollToTop?(scrollView) ?? true
        else { return }
        scrollView.contentOffset = CGPoint(x: scrollView.contentOffset.x, y: -scrollView.adjustedContentInset.top)
        scrollView.delegate?.scrollViewDidScrollToTop?(scrollView)
    }

    @Test func aStatusBarTapLeavesTheDisplayedMonthOnScreen() {
        let view = makeCalendar(start: date(2024, 1, 15), end: date(2024, 3, 10), direction: .vertical)
        view.setDisplayDate(date(2024, 3, 1))
        tapStatusBar()
        view.layoutIfNeeded()
        let visible = view.collectionView.indexPathsForVisibleItems
        #expect(!visible.isEmpty && visible.allSatisfy { $0.section == 2 }, "March's days are on screen")
        #expect(view.displayDate == date(2024, 3, 1))
        #expect(view.headerView.monthLabel.text == "March 2024")
        #expect(delegate(of: view).scrolledTo.last == date(2024, 3, 1))
    }

    @Test func aStatusBarTapScrollsTheHostsListBesideTheCalendar() {
        let view = makeCalendar(start: date(2024, 1, 15), end: date(2024, 3, 10))
        let list = UIScrollView(frame: CGRect(x: 0, y: 420, width: 350, height: 80))
        list.contentSize = CGSize(width: 350, height: 1000)
        list.contentOffset = CGPoint(x: 0, y: 300)
        Self.window.addSubview(list)
        tapStatusBar()
        #expect(list.contentOffset.y == 0, "the host's list scrolls to its top")
        #expect(view.displayDate == date(2024, 1, 1))
    }

    // MARK: Long press

    @Test func longPressReportsTheDayAndItsEvents() {
        let view = makeCalendar(start: date(2024, 1, 1), end: date(2024, 1, 31))
        view.events = [
            CalendarEvent(title: "a", startDate: date(2024, 1, 10), endDate: date(2024, 1, 10).addingTimeInterval(3600))
        ]
        view.layoutIfNeeded()
        let gesture = FakeLongPress()
        gesture.point = cell(view, IndexPath(item: 9, section: 0))!.center
        view.handleLongPress(gesture: gesture)
        #expect(delegate(of: view).longPressed.count == 1)
        #expect(delegate(of: view).longPressed.first?.0 == date(2024, 1, 10))
        #expect(delegate(of: view).longPressed.first?.1?.map(\.title) == ["a"])

        gesture.point = cell(view, IndexPath(item: 11, section: 0))!.center
        view.handleLongPress(gesture: gesture)
        #expect(delegate(of: view).longPressed.last?.0 == date(2024, 1, 12))
        #expect(delegate(of: view).longPressed.last?.1 == nil, "no events is reported as nil")

        gesture.fakeState = .changed
        view.handleLongPress(gesture: gesture)
        #expect(delegate(of: view).longPressed.count == 2, "only the beginning of a press counts")

        gesture.fakeState = .began
        gesture.point = CGPoint(x: -100, y: -100)
        view.handleLongPress(gesture: gesture)
        #expect(delegate(of: view).longPressed.count == 2, "a press outside the grid is ignored")
    }

    @Test func longPressReportsDaysThatCannotBeTapped() throws {
        // Deliberate: apps add an event to any day with a long press, whether it can be selected
        // or not.
        let view = makeCalendar(start: date(2024, 1, 10), end: date(2024, 1, 20))
        view.style.showAdjacentDays = true
        view.layoutIfNeeded()
        let gesture = FakeLongPress()

        // 5 January is before the start: no tap, no highlight, but a long press.
        let early = IndexPath(item: 4, section: 0)
        #expect(view.isOutOfRange(early))
        #expect(view.collectionView(view.collectionView, shouldSelectItemAt: early) == false)
        #expect(view.collectionView(view.collectionView, shouldHighlightItemAt: early) == false)
        gesture.point = try #require(cell(view, early)).center
        view.handleLongPress(gesture: gesture)
        #expect(delegate(of: view).longPressed.map(\.0) == [date(2024, 1, 5)])

        // 25 January is after the end.
        gesture.point = try #require(cell(view, IndexPath(item: 24, section: 0))).center
        view.handleLongPress(gesture: gesture)
        #expect(delegate(of: view).longPressed.map(\.0) == [date(2024, 1, 5), date(2024, 1, 25)])

        // 15 January is in range, but the delegate refuses it.
        delegate(of: view).canSelect = { _ in false }
        let refused = IndexPath(item: 14, section: 0)
        #expect(view.collectionView(view.collectionView, shouldSelectItemAt: refused) == false)
        gesture.point = try #require(cell(view, refused)).center
        view.handleLongPress(gesture: gesture)
        #expect(delegate(of: view).longPressed.last?.0 == date(2024, 1, 15))
        #expect(view.selectedDates == [], "a long press selects nothing")

        // 1 February, shown after January's days, is not a day of the month on screen.
        let adjacent = try #require(cell(view, IndexPath(item: 31, section: 0)))
        #expect(adjacent.configuration.isAdjacent)
        gesture.point = adjacent.center
        view.handleLongPress(gesture: gesture)
        #expect(delegate(of: view).longPressed.count == 3, "the neighbouring months' days are not reported")
    }

    // MARK: Right to left

    @Test func rightToLeftLayoutMirrorsTheGridUnlessForcedLeftToRight() throws {
        let view = makeCalendar(start: date(2024, 1, 1), end: date(2024, 1, 31))
        view.semanticContentAttribute = .forceRightToLeft
        #expect(view.effectiveUserInterfaceLayoutDirection == .rightToLeft)
        view.forceLtr = true
        view.layoutIfNeeded()
        #expect(view.collectionView.effectiveUserInterfaceLayoutDirection == .leftToRight)
        #expect(cell(view, IndexPath(item: 0, section: 0))?.frame.minX == 0)

        view.forceLtr = false
        view.layoutIfNeeded()
        #expect(view.collectionView.effectiveUserInterfaceLayoutDirection == .rightToLeft)
        let first = try #require(cell(view, IndexPath(item: 0, section: 0)))
        #expect(first.frame.maxX == view.collectionView.bounds.width, "Monday sits on the right")
        #expect(first.frame.minX > (cell(view, IndexPath(item: 6, section: 0))?.frame.minX ?? .infinity))
        #expect(
            view.headerView.dayLabels.first!.frame.minX > view.headerView.dayLabels.last!.frame.minX,
            "Monday sits on the right")
        #expect(view.collectionView.transform == .identity, "the layout mirrors the frames, not the views")
        #expect(first.transform == .identity)

        view.forceLtr = true
        view.layoutIfNeeded()
        #expect(cell(view, IndexPath(item: 0, section: 0))?.frame.minX == 0)
    }

    @Test func rightToLeftMonthsRunFromRightToLeft() throws {
        let view = makeCalendar(start: date(2024, 1, 1), end: date(2024, 3, 31))
        view.semanticContentAttribute = .forceRightToLeft
        view.forceLtr = false
        view.layoutIfNeeded()
        let width = view.collectionView.bounds.width
        #expect(view.displayDate == date(2024, 1, 1))
        #expect(view.collectionView.contentOffset.x == 2 * width, "the first month is the last page")
        #expect(cell(view, IndexPath(item: 0, section: 0))?.frame.maxX == 3 * width)

        view.goToNextMonth()
        finishAnimation(view, at: CGPoint(x: width, y: 0))
        #expect(view.displayDate == date(2024, 2, 1))

        view.setDisplayDate(date(2024, 3, 15))
        #expect(view.collectionView.contentOffset.x == 0)
        #expect(delegate(of: view).scrolledTo.last == date(2024, 3, 1))

        view.collectionView.contentOffset = CGPoint(x: 2 * width, y: 0)
        view.scrollViewDidEndDecelerating(view.collectionView)
        view.layoutIfNeeded()
        #expect(view.displayDate == date(2024, 1, 1), "swiping right goes back a month")

        let gesture = FakeLongPress()
        gesture.point = try #require(cell(view, IndexPath(item: 9, section: 0))).center
        view.handleLongPress(gesture: gesture)
        #expect(delegate(of: view).longPressed.last?.0 == date(2024, 1, 10), "hit-testing follows the frames")

        view.forceLtr = true
        view.layoutIfNeeded()
        #expect(view.collectionView.contentOffset.x == 0, "the displayed month stays on screen")
        #expect(view.displayDate == date(2024, 1, 1))
    }

    @Test func rightToLeftDoesNotDependOnTheOrderOfAssignment() throws {
        let view = makeCalendar(start: date(2024, 1, 1), end: date(2024, 3, 31))
        let width = view.collectionView.bounds.width
        // The flag first, the direction second: the other tests set them the other way round.
        view.forceLtr = false
        view.semanticContentAttribute = .forceRightToLeft
        view.layoutIfNeeded()
        #expect(view.collectionView.effectiveUserInterfaceLayoutDirection == .rightToLeft)
        #expect(view.headerView.effectiveUserInterfaceLayoutDirection == .rightToLeft)
        #expect(view.displayDate == date(2024, 1, 1))
        #expect(view.collectionView.contentOffset.x == 2 * width, "the displayed month stays on screen")
        #expect(try #require(cell(view, IndexPath(item: 0, section: 0))).frame.maxX == 3 * width)
        #expect(view.headerView.dayLabels.first!.frame.minX > view.headerView.dayLabels.last!.frame.minX)

        view.semanticContentAttribute = .forceLeftToRight
        view.layoutIfNeeded()
        #expect(view.collectionView.effectiveUserInterfaceLayoutDirection == .leftToRight)
        #expect(view.collectionView.contentOffset.x == 0)
        #expect(cell(view, IndexPath(item: 0, section: 0))?.frame.minX == 0)
        #expect(delegate(of: view).scrolledTo == [date(2024, 1, 1)], "flipping is not scrolling")
    }

    @Test func rightToLeftFollowsTheLayoutDirectionTrait() {
        let view = makeCalendar(start: date(2024, 1, 1), end: date(2024, 3, 31))
        let width = view.collectionView.bounds.width
        view.forceLtr = false
        view.setDisplayDate(date(2024, 3, 1))
        view.layoutIfNeeded()
        #expect(view.collectionView.contentOffset.x == 2 * width)

        // As when the app's language, or a parent's trait override, turns right to left.
        view.traitOverrides.layoutDirection = .rightToLeft
        view.layoutIfNeeded()
        #expect(view.collectionView.effectiveUserInterfaceLayoutDirection == .rightToLeft)
        #expect(view.displayDate == date(2024, 3, 1))
        #expect(view.collectionView.contentOffset.x == 0, "March, the last month, is the first page")
        #expect(cell(view, IndexPath(item: 0, section: 2))?.frame.maxX == width)

        view.traitOverrides.layoutDirection = .leftToRight
        view.layoutIfNeeded()
        #expect(view.collectionView.effectiveUserInterfaceLayoutDirection == .leftToRight)
        #expect(view.collectionView.contentOffset.x == 2 * width)

        // A view that forces left to right ignores the trait.
        view.forceLtr = true
        view.traitOverrides.layoutDirection = .rightToLeft
        view.layoutIfNeeded()
        #expect(view.collectionView.effectiveUserInterfaceLayoutDirection == .leftToRight)
    }

    @Test func rightToLeftFollowsTheViewIntoAnotherHierarchy() {
        let view = makeCalendar(start: date(2024, 1, 1), end: date(2024, 3, 31))
        let width = view.collectionView.bounds.width
        view.forceLtr = false
        view.layoutIfNeeded()
        #expect(view.collectionView.effectiveUserInterfaceLayoutDirection == .leftToRight)

        let container = UIView(frame: Self.window.bounds)
        container.traitOverrides.layoutDirection = .rightToLeft
        Self.window.addSubview(container)
        container.addSubview(view)
        view.layoutIfNeeded()
        #expect(view.collectionView.effectiveUserInterfaceLayoutDirection == .rightToLeft)
        #expect(view.displayDate == date(2024, 1, 1))
        #expect(view.collectionView.contentOffset.x == 2 * width)
    }

    @Test func aCalendarThatStartsRightToLeftDisplaysItsFirstMonth() {
        let view = CalendarView(frame: CGRect(x: 0, y: 0, width: 350, height: 420))
        view.forceLtr = false
        view.semanticContentAttribute = .forceRightToLeft
        view.style = makeStyle()
        let dataSource = FixedDataSource(start: date(2024, 1, 1), end: date(2024, 3, 31))
        let delegate = RecordingDelegate()
        retained.objects.append(dataSource)
        retained.objects.append(delegate)
        view.dataSource = dataSource
        view.delegate = delegate
        Self.window.addSubview(view)
        view.layoutIfNeeded()
        #expect(view.displayDate == date(2024, 1, 1), "the first month, although it is the last page")
        #expect(view.headerView.monthLabel.text == "January 2024")
        #expect(view.collectionView.contentOffset.x == 2 * view.collectionView.bounds.width)
        #expect(delegate.scrolledTo == [date(2024, 1, 1)])
        #expect(cell(view, IndexPath(item: 0, section: 0))?.configuration.day == 1)
    }

    // MARK: Appearance

    @Test func cellBordersFollowAnAppearanceChange() {
        let view = makeCalendar(start: date(2024, 1, 1), end: date(2024, 1, 31))
        view.style.cellSelectedBorderColor = UIColor { $0.userInterfaceStyle == .dark ? .white : .black }
        view.selectDate(date(2024, 1, 10))
        view.layoutIfNeeded()
        let selected = cell(view, IndexPath(item: 9, section: 0))!
        view.traitOverrides.userInterfaceStyle = .light
        view.layoutIfNeeded()
        #expect(selected.dayBackgroundView.layer.borderColor.map { UIColor(cgColor: $0) } == UIColor.black)
        view.traitOverrides.userInterfaceStyle = .dark
        view.layoutIfNeeded()
        #expect(selected.dayBackgroundView.layer.borderColor.map { UIColor(cgColor: $0) } == UIColor.white)
    }

    @Test func cellBordersFollowAContrastChange() {
        let view = makeCalendar(start: date(2024, 1, 1), end: date(2024, 1, 31))
        view.style.cellSelectedBorderColor = UIColor { $0.accessibilityContrast == .high ? .black : .gray }
        view.selectDate(date(2024, 1, 10))
        view.layoutIfNeeded()
        let selected = cell(view, IndexPath(item: 9, section: 0))!
        view.traitOverrides.accessibilityContrast = .normal
        view.layoutIfNeeded()
        #expect(selected.dayBackgroundView.layer.borderColor.map { UIColor(cgColor: $0) } == UIColor.gray)
        view.traitOverrides.accessibilityContrast = .high
        view.layoutIfNeeded()
        #expect(selected.dayBackgroundView.layer.borderColor.map { UIColor(cgColor: $0) } == UIColor.black)
    }

    @Test func cellBordersResolveAgainstTheCellsOwnAppearance() {
        let dynamic = UIColor { $0.userInterfaceStyle == .dark ? .white : .black }
        let dayCell = CalendarDayCell(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        Self.window.addSubview(dayCell)
        dayCell.traitOverrides.userInterfaceStyle = .dark
        dayCell.layoutIfNeeded()
        #expect(dayCell.traitCollection.userInterfaceStyle == .dark)
        // The current trait collection is light, as it can be during cellForItemAt.
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            var style = CalendarView.Style()
            style.cellBorderColor = dynamic
            dayCell.configuration = DayCellConfiguration(day: 7, style: style)
            #expect(dayCell.dayBackgroundView.layer.borderColor.map { UIColor(cgColor: $0) } == UIColor.white)
            style.cellSelectedBorderColor = dynamic
            dayCell.configuration = DayCellConfiguration(day: 7, style: style)
            dayCell.isSelected = true
            #expect(dayCell.dayBackgroundView.layer.borderColor.map { UIColor(cgColor: $0) } == UIColor.white)
        }
    }

    // MARK: Archived views

    @Test func aViewDecodedFromAnArchiveWorks() throws {
        let original = CalendarView(frame: CGRect(x: 0, y: 0, width: 350, height: 420))
        let data = try NSKeyedArchiver.archivedData(withRootObject: original, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let decoded = try #require(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? CalendarView)
        decoded.awakeFromNib()
        #expect(decoded.subviews.filter { $0 is UICollectionView }.count == 1, "setup runs once")
        #expect(decoded.subviews.filter { $0 is CalendarHeaderView }.count == 1)
        #expect(decoded.collectionView.superview === decoded, "the archived grid is replaced by the view's own")
        #expect(decoded.headerView.superview === decoded)
        #expect(decoded.headerView.monthLabel.superview === decoded.headerView)
        #expect(decoded.headerView.dayLabels.count == 7)
        Self.window.addSubview(decoded)
        decoded.layoutIfNeeded()
        #expect(decoded.numberOfSections(in: decoded.collectionView) == 1)
        #expect(cell(decoded, decoded.indexPathForDate(Date())!)?.configuration.isToday == true)
    }
}
