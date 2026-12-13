# Day selection

A user taps a day to select it and taps it again to deselect it. The Classic tab holds one selected
day at a time and starts with tomorrow selected. The Default tab holds several, starts with today
+2, +3 and +4 selected, lists them under the calendar, and refuses Sundays.

## Sub-features

- `select-single` selects a day on Classic and deselects the one selected before.
- `select-toggle` deselects a selected day when it is tapped again.
- `select-callback` reports each selection with its events to the delegate on Classic.
- `select-multiple` keeps several days selected on Default.
- `select-refused` leaves a day the delegate refuses unselected and reports it disabled.

## How to get to it (user POV)

- Tap a day in the grid on the Classic tab.
- Tap one or more days in the grid on the Default tab.
- Tap a Sunday on the Default tab.

## Driving it with kdverify

Preconditions:

- `kdverify relaunch -tab 0 -sampleEvents`, and `kdverify doctor` passes.
- Today +1, +2 and +5 fall in the month on screen. Otherwise pick offsets that do.

- **Initial state.** Tomorrow is selected. Step `assert-selected cell:label^=$(kdverify day 1)`.
- **Select replaces.** Tap today +2. Steps `tap cell:label^=$(kdverify day 2)`,
  `assert-selected cell:label^=$(kdverify day 2)` and
  `assert-not-selected cell:label^=$(kdverify day 1)`.
- **Toggle.** Tap it again. Steps `tap cell:label^=$(kdverify day 2)` and
  `assert-not-selected cell:label^=$(kdverify day 2)`.
- **Callback.** After the `ui` call, run `kdverify stdout`. It holds one `Did Select:` line per
  selection, with the number of events on that day and a line for each event. The first line is
  the app selecting tomorrow at launch, and a deselection prints nothing. The dates are printed in
  UTC, so a day reads as the evening before in time zones ahead of UTC.
- **Multiple.** Open Default and add a day. Steps `tap button:label^=Default`,
  `tap cell:label^=$(kdverify day 5)`, `assert-selected cell:label^=$(kdverify day 5)`,
  `assert-selected cell:label^=$(kdverify day 3)` and `find staticText:label^=Selected`. The label
  lists four dates.
- **Deselect one of several.** Tap today +3. Steps `tap cell:label^=$(kdverify day 3)`,
  `assert-not-selected cell:label^=$(kdverify day 3)` and `find staticText:label^=Selected`. The
  label lists three dates and the others stay selected.
- **Refused day.** Tap a Sunday. Steps `assert-disabled cell:label^=Sunday,`,
  `tap cell:label^=Sunday,`, `assert-not-selected cell:label^=Sunday,` and
  `find staticText:label^=Selected`. The label is unchanged.
- **Proof.** Step `screenshot day-selection`. The log carries each tap and the state after it.

## Gotchas

- `tap` reports the state before the tap. Read the state after it from the next `assert-…` or
  `find`.
- A day whose offset lands in another month is off screen, and the tap fails with "none is on
  screen". Navigate first.
- The Default tab's initial selection moves with today's date. If today +2, +3 or +4 is a Sunday,
  read the starting state with `find staticText:label^=Selected` before asserting on it.
- `cell:label^=Sunday,` matches every Sunday in the month; steps act on the first one on screen.
- Once, on a simulator created seconds earlier, the first tap on a day was logged as done and
  changed nothing. Five relaunches did not repeat it. If a tap passes and its assert fails, look at
  `failure.png`, rerun the recipe once from `relaunch`, and report both runs.
