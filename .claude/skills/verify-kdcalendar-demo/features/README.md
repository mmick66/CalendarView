# KDCalendarDemo verification map

This directory is the maintained source for verifying what a user can see and do in KDCalendarDemo.
Read this index before driving the app, then use the matching feature file as the recipe.

## Baseline preconditions

- Put the harness on `PATH`: `export PATH="$PWD/.claude/skills/verify-kdcalendar-demo/scripts:$PATH"`,
  from the repository root, at the start of each shell command.
- Start from `kdverify launch -tab 0 -sampleEvents` after any code change, or
  `kdverify relaunch <arguments>` when only the app's state needs resetting.
- Run `kdverify doctor` and require every line to pass, with the arguments you started.
- The app runs in `en_US` on today's date. Sample events sit on today −3 (two), +1, +2, +5, +8 to
  +10 (one three-day event), +14 and +21.
- Never drive a simulator this checkout's `kdverify` did not start.

## Driving conventions

- Start every recipe with the `relaunch` its preconditions name, so earlier taps do not leak in.
- Find days by label prefix, `cell:label^=$(kdverify day N)`, never by position.
- Treat every command as literal. Keep step text unchanged, apart from the evidence name.
- Put a recipe's steps in one `kdverify ui` call; each call costs about 30 seconds.
- A day in another month is off screen. Navigate to its month before tapping it.
- Use `find` to read a label or state into the log; use `assert-…` to make the run fail on it.

## Proof and skip reporting

- Capture the action and the resulting state in the same `log.txt`, not only a final screenshot.
- Add a screenshot for anything about looks: the driver reads accessibility, not pixels.
- Check the second view each recipe names (a label, a list, the app's output, a relaunch).
- Record the feature file and the entry point used next to the evidence folder name.
- Report an unreachable path with the step that failed and the unmet precondition.
- Do not report a skipped entry point as verified through a different one.

## Feature entry contract

Each feature file starts with an H1 title and one paragraph describing what the user sees. It then
uses exactly four H2 sections in this order.

1. `Sub-features` lists short IDs with one line for each behaviour.
2. `How to get to it (user POV)` lists every user entry point.
3. `Driving it with kdverify` starts with `Preconditions:` and uses labelled bullets that pair each
   user action with exact steps and the observable result.
4. `Gotchas` lists traps that can waste or invalidate a verification run.

Keep implementation details out of the map. Name only user paths, stable handles, required state,
commands and observable proof.

## Features

- [Month navigation](./month-navigation.md) covers buttons, swipes in both directions, the range
  limits, the month callbacks and the SwiftUI `Today` button.
- [Day selection](./day-selection.md) covers single selection on Classic and multiple selection
  with disabled days on Default.
- [SwiftUI selection modes](./swiftui-selection.md) covers single, multiple and range modes, the
  selection binding in both directions and the row list.
- [Events](./events.md) covers sample events, the calendar permission prompt, adding an event by
  long press, persistence and the denied state.
- [Locale and layout direction](./locale-and-direction.md) covers another region and calendar, and
  a forced right-to-left interface.

Not mapped yet: the Classic tab's date picker as a way to jump to a month, Dynamic Type, dark mode
and device rotation.
