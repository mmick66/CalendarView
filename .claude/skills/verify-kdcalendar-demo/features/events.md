# Events

A day with events shows a dot, and VoiceOver reads the number of events after the date. The Default
and SwiftUI tabs always show fixed sample events. The Classic tab shows them with `-sampleEvents`,
and without it loads the system calendar: it asks for access, shows that calendar's events, and
adds one when the user long-presses a day and names it.

## Sub-features

- `events-sample` marks the days of the sample events.
- `events-permission` asks for calendar access on first launch and loads events once allowed.
- `events-add` adds an event to the system calendar from a long press.
- `events-cancel` adds nothing when the alert is cancelled.
- `events-persist` shows a saved event again after a relaunch.
- `events-denied` shows an error and no events when access is refused.

## How to get to it (user POV)

- Open any tab and look at the dots under the days.
- Open the Classic tab for the first time and answer the calendar access prompt.
- Long-press a day on the Classic tab, type a title and tap `Create`, or tap `Cancel`.

## Driving it with kdverify

Preconditions:

- `kdverify doctor` passes. Each bullet names its own `relaunch`.
- A new simulator's calendar is not empty: it holds birthdays from the sample contacts, four in
  the year ahead. Events added here stay on it until `kdverify cleanup`. So read a day's label
  before adding to it, and compare with the label after.
- Today +4 has no sample event and falls in the month on screen. Otherwise pick such a day.

- **Sample events.** Run `kdverify relaunch -tab 0 -sampleEvents`. Steps
  `assert-exists cell:label=$(kdverify day 1), 1 event`,
  `assert-exists cell:label=$(kdverify day -3), 2 events` and `screenshot sample-events`. The
  screenshot shows a dot under each of those days.
- **Permission prompt.** Run `kdverify calendar reset` and `kdverify relaunch -tab 0`. Steps
  `screenshot permission-prompt` and `system-tap Allow Full Access`. The screenshot shows the
  system's prompt over the app, and the tap dismisses it.
- **Add.** Long-press today +4. Steps `find cell:label^=$(kdverify day 4)`,
  `longpress cell:label^=$(kdverify day 4)`, `wait alert:label=Create New Event`,
  `type Verification event`, `tap button:label=Create`, `assert-missing alert`, `sleep 1` and
  `find cell:label^=$(kdverify day 4)`. The second `find` reports one event more than the first.
- **Cancel.** Long-press today +6 and cancel. Steps `find cell:label^=$(kdverify day 6)`,
  `longpress cell:label^=$(kdverify day 6)`, `wait alert:label=Create New Event`,
  `tap button:label=Cancel`, `assert-missing alert` and `find cell:label^=$(kdverify day 6)`. Both
  `find` lines report the same label.
- **Persist.** Run `kdverify relaunch -tab 0`. Step `find cell:label^=$(kdverify day 4)`. The day
  still reports the event, now loaded from the simulator's calendar.
- **Denied.** Run `kdverify calendar revoke` and `kdverify relaunch -tab 0`. Steps
  `wait alert:label=Events Loading Error`, `tap button:label=Ok`, `assert-missing alert` and
  `assert-exists cell:label=$(kdverify day 4)`. The day's label is the bare date: no events load.
- **Restore.** Run `kdverify calendar grant` and `kdverify relaunch -tab 0 -sampleEvents` so the
  next recipe starts from the baseline.
- **Proof.** Add `screenshot events` after the step the claim is about. For a saved event the
  proof is the label before, the label after, and the label after the relaunch.

## Gotchas

- `-sampleEvents` keeps the Classic tab away from the system calendar. It proves dots and labels,
  and nothing about loading, saving or permission.
- `kdverify calendar grant` allows access without showing the prompt. Use `reset` when the prompt
  itself is the claim.
- Changing the permission stops the app. Always `relaunch` after `kdverify calendar …`.
- While an alert is up, the controls behind it are reported "off screen" and cannot be tapped.
- `type` goes to the focused field. The alert focuses its text field itself; wait for the alert
  first.
- The label reads `1 event` in the singular and `2 events` in the plural.
- The three-day sample event covers today +8 to +10 and counts as one event on each of them.
