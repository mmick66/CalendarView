# SwiftUI selection modes

The SwiftUI tab shows `KDCalendarView` bound to a list of selected dates. A segmented control picks
single, multiple or range selection, two buttons write to the binding from outside the calendar,
and a list under them shows one row per selected day. It starts in range mode with nothing
selected.

## Sub-features

- `mode-range` selects every day between two taps.
- `mode-single` keeps only the last day tapped.
- `mode-multiple` keeps each day tapped.
- `binding-out` shows the calendar's selection in the row list.
- `binding-in` shows a selection assigned by `Select this week` or `Clear` in the calendar.

## How to get to it (user POV)

- Open the SwiftUI tab and tap days in the grid.
- Tap `Single`, `Multiple` or `Range` in the segmented control.
- Tap `Select this week` or `Clear` under it.

## Driving it with kdverify

Preconditions:

- `kdverify relaunch -tab 2 -sampleEvents`, and `kdverify doctor` passes.
- Today +2 to +5 fall in the month on screen. Otherwise pick offsets that do.

- **Range.** Tap the two ends. Steps `tap cell:label^=$(kdverify day 2)`,
  `tap cell:label^=$(kdverify day 5)`, `assert-selected cell:label^=$(kdverify day 3)` and
  `assert-selected cell:label^=$(kdverify day 4)`. The days between are selected too.
- **Binding out.** Count the rows. Step `assert-count 4 staticText:label*=, 20`. The list has one
  row for each of the four days.
- **Clear.** Tap `Clear`. Steps `tap button:label=Clear`,
  `assert-not-selected cell:label^=$(kdverify day 3)` and `assert-count 0 staticText:label*=, 20`.
- **Single.** Switch mode and tap two days. Steps `tap button:label=Single`,
  `tap cell:label^=$(kdverify day 2)`, `tap cell:label^=$(kdverify day 5)`,
  `assert-not-selected cell:label^=$(kdverify day 2)`,
  `assert-selected cell:label^=$(kdverify day 5)` and `assert-count 1 staticText:label*=, 20`.
- **Multiple.** Switch mode and add a day. Steps `tap button:label=Multiple`,
  `tap cell:label^=$(kdverify day 2)`, `assert-selected cell:label^=$(kdverify day 2)`,
  `assert-selected cell:label^=$(kdverify day 5)` and `assert-count 2 staticText:label*=, 20`.
- **Binding in.** Tap `Select this week`. Steps `tap button:label=Select this week`,
  `assert-selected cell:label^=$(kdverify day 0)` and `assert-count 7 staticText:label*=, 20`. The
  grid row that holds today, Monday to Sunday, is selected and listed. Assert its first and last
  day selected and the days either side not selected.
- **Proof.** Step `screenshot swiftui-selection`. The log carries each mode's taps and counts.

## Gotchas

- `staticText:label*=, 20` matches the rows, whose text is a full date with a year, and not the
  month titles, which have no comma. A day cell is a `cell`, so it is not counted.
- In single mode `Select this week` leaves one day selected, the last of the week. Use multiple or
  range mode to see all seven.
- The selected segment is the `button` reported as selected: `assert-selected button:label=Range`.
- The grid is narrower than the screen here. Swipe on `collectionView`, which is the calendar; the
  row list is a second collection view further down.
- A week that crosses a month boundary has days off screen, and the count of selected cells on
  screen is then below seven. Count the rows instead.
