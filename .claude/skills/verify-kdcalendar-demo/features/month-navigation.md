# Month navigation

The calendar shows one month at a time. A user moves between months with the Classic tab's buttons
or by swiping the grid, sideways on Classic and SwiftUI and vertically on Default, and cannot go
past the range the screen allows. The title and the screen's own controls follow the month.

## Sub-features

- `nav-buttons` moves one month with `Previous` and `Next` on Classic.
- `nav-swipe-horizontal` pages by swiping left and right on Classic and SwiftUI.
- `nav-swipe-vertical` pages by swiping up and down on Default.
- `nav-range-limit` stops at the first month of the range.
- `nav-callback` reports the new month: the date picker on Classic, the label on Default, the
  navigation title on SwiftUI.
- `nav-today` returns to the current month with `Today` on SwiftUI.

## How to get to it (user POV)

- Tap `Previous` or `Next` under the calendar on the Classic tab.
- Swipe the grid left or right on the Classic or SwiftUI tab.
- Swipe the grid up or down on the Default tab.
- Tap `Today` in the SwiftUI tab's navigation bar.

## Driving it with kdverify

Preconditions:

- `kdverify relaunch -tab 0 -sampleEvents`, and `kdverify doctor` passes.
- Replace `<this month>`, `<next month>` and `<last month>` with titles such as `December 2026`,
  `January 2027` and `November 2026` for today's date.

- **Next button.** Tap `Next`. Steps `tap button:label=Next` and
  `wait staticText:label=<next month>`. The title changes to next month.
- **Callback on Classic.** Read the picker. Step `find button:label=Date Picker`. Its value is the
  first day of next month, such as `Jan 1, 2027`.
- **Previous button.** Tap `Previous`. Steps `tap button:label=Previous` and
  `wait staticText:label=<this month>`.
- **Swipe forward and back.** Swipe the grid. Steps `swipe left collectionView`,
  `wait staticText:label=<next month>`, `swipe right collectionView` and
  `wait staticText:label=<this month>`.
- **Range limit.** Go back twice. Steps `swipe right collectionView`,
  `wait staticText:label=<last month>`, `swipe right collectionView`, `sleep 1` and
  `assert-exists staticText:label=<last month>`. Classic starts one month before today, so the
  second swipe changes nothing.
- **Vertical paging.** Open Default and swipe. Steps `tap button:label^=Default`,
  `swipe up collectionView` and `assert-exists staticText:label=didScrollToMonth: <next month>`,
  then `swipe down collectionView` and
  `assert-exists staticText:label=didScrollToMonth: <this month>`.
- **Today on SwiftUI.** Open SwiftUI, leave the month and come back. Steps
  `tap button:label=SwiftUI`, `swipe left collectionView`, `assert-exists id=<next month>`,
  `tap button:label=Today`, `sleep 1` and `assert-exists id=<this month>`.
- **Proof.** Step `screenshot month-navigation` at the point the claim is about. The log carries
  each title the run waited for.

## Gotchas

- The month title appears twice on the SwiftUI tab, in the navigation bar and in the calendar's
  header. `id=<month>` matches only the navigation bar.
- A swipe that cannot move does not fail. Assert the title after it.
- Paging animates. Use `wait` or `assert-exists`, which retry, or `sleep 1` before a `find`.
- The ranges differ: Classic runs from one month back to twelve ahead, Default from two back to six
  ahead, SwiftUI from one back to three ahead.
- The Default tab's button reads `Default` before and after its first visit. A tab's title only
  changes once the tab has loaded, so `sleep 2` after opening it before reading the label.
