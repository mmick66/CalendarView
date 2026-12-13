---
name: verify-kdcalendar-demo
description: Drive the KDCalendarDemo iOS app in a simulator the way a user does (taps, long presses, swipes, typing) and capture proof that a change to KDCalendar works. Use after changing anything a user can see or touch in CalendarView, its selection, scrolling, events, styling or the SwiftUI wrapper, when the unit tests alone do not show the behaviour on screen, or when asked to prove, demo or screenshot a change in the real app.
---

# Verify KDCalendar in the demo app

KDCalendar is a library, so the surface a user touches is the demo app in `Example/` (bundle
`com.karmadust.KDCalendarDemo`). It has three tabs: **Classic** (UIKit, horizontal paging, single
selection, system calendar events), **Default** (UIKit, vertical paging, multiple selection, a
delegate that disables Sundays) and **SwiftUI** (`KDCalendarView` with selection modes).

`scripts/kdverify` does everything: it owns one simulator per checkout, builds and starts the app,
and performs steps through a small XCUITest driver in `driver/`. Nothing needs installing beyond
Xcode. Run it from the repository root, and put it on `PATH` at the start of each shell command:

```bash
export PATH="$PWD/.claude/skills/verify-kdcalendar-demo/scripts:$PATH"
```

Read [`features/README.md`](features/README.md) before driving. It indexes one recipe per feature;
use the matching file rather than improvising, and add to it when you learn something.

## Launch

```bash
kdverify launch -tab 0 -sampleEvents
```

This creates the simulator `KDCalendar verify <checkout folder>` if there is none (iPhone 17 Pro,
newest installed iOS), boots it without opening Simulator.app, builds the demo app and the driver
into `.build/verify/`, installs the app and starts it. It returns only when the tab bar is on
screen, and prints one `✔` line per stage. A cold run takes about 90 seconds; later runs rebuild
only what changed. Run it again after every code change: it is the only command that rebuilds.

Arguments after `launch` go to the app:

- `-tab N` opens tab N: 0 Classic, 1 Default, 2 SwiftUI.
- `-sampleEvents` gives the Classic tab eight fixed events around today and keeps it away from the
  system calendar. The other two tabs always use those sample events.

`kdverify relaunch <arguments>` restarts the installed app with other arguments in a few seconds,
without building. Use it to reset the app's state between recipes.

The app starts in `en_US` whatever the Mac's region is, so the labels in the recipes hold on every
machine. `KDV_LOCALE=ar_SA kdverify relaunch …` starts it in another locale.

## Doctor

```bash
kdverify doctor
```

Read-only, about two seconds, exit status 0 only when everything holds. Run it before the first
drive and whenever something looks off. It checks that:

- this checkout's simulator exists and is booted;
- the build is newer than every file in `Sources/`, `Example/KDCalendarDemo/` and `Package.swift`,
  so the app on screen is this checkout's code;
- the installed app is that build;
- the driver is built and current;
- the app is running as the process `kdverify` started, and with which arguments and locale.

A `✘` line names the problem; `kdverify launch <arguments>` fixes all of them. If the last line
shows arguments or a start time that are not yours, another run is driving this simulator. Do not
relaunch over it: say so and stop.

## Drive

```bash
kdverify ui <evidence> '<step>' '<step>' …
```

Steps run in order in the running app and stop at the first failure. `<evidence>` names a folder in
`.build/verify/evidence/`; calls with the same name add to it. Each call costs about 30 seconds
before its first step, so put a whole recipe in one call. The app keeps its state between calls.

| Step | What it does |
| --- | --- |
| `tap <selector>` | Taps the matching element that is on screen. |
| `tap-at <x> <y>` | Taps the screen at that point, in points from the top left. `tap-at 100 20` taps the status bar; the top centre is the Dynamic Island, which takes the tap. |
| `longpress <selector>` | Presses it for one second. |
| `swipe left\|right\|up\|down [selector]` | Swipes on the element, or on the window. |
| `type <text>` | Types into the focused field. |
| `wait <selector>` | Waits up to 10 seconds for a match. |
| `assert-exists`, `assert-missing <selector>` | Fails unless a match is there, or gone within 5 seconds. |
| `assert-selected`, `assert-not-selected <selector>` | Checks the selected state VoiceOver reports. |
| `assert-enabled`, `assert-disabled <selector>` | Checks the enabled state. |
| `assert-count <n> <selector>` | Fails unless exactly n elements match. |
| `find <selector>` | Lists every match with its label, value and state. Never fails. |
| `screenshot <name>` | Writes `<name>.png` into the evidence folder. |
| `tree <name>` | Writes the whole element tree to `<name>.txt`. |
| `sleep <seconds>` | Waits. |
| `system-tap <label>` | Taps a button in a system prompt, such as a permission alert. |

A selector is `[type:]attribute`, where the attribute is `label=TEXT` (exact), `label^=PREFIX`,
`label*=PART`, `id=…` or `value=…`, or it is a bare type. The types this app uses are `button`,
`cell`, `staticText`, `collectionView`, `alert`, `textField`, `navigationBar`, `tabBar` and
`segmentedControl`. Nothing is quoted inside a step: the selector is the rest of the line.

The handles this app gives you:

- **A day** is `cell:label^=<full date>`. Its label is the full date, then `, Today`, then
  `, N events`, as in `Saturday, December 12, 2026, Today` or `Monday, December 14, 2026, 1 event`.
  Use the prefix form so the suffixes do not matter. `kdverify day <offset>` prints the date of
  today plus `<offset>` days in that format: `"tap cell:label^=$(kdverify day 2)"`.
- **The month title** is `staticText:label=December 2026`. On the SwiftUI tab the navigation bar
  carries it too, as `navigationBar` with that text as its id.
- **Tabs** are `button:label=Classic`, `button:label^=Default` and `button:label=SwiftUI`.
- **Classic** has `button:label=Previous`, `button:label=Next` and `button:label=Date Picker`,
  whose value is the date it shows.
- **Default** has `staticText:label^=didScrollToMonth` and `staticText:label^=Selected`.
- **SwiftUI** has `button:label=Single`, `Multiple`, `Range`, `Select this week`, `Clear` and
  `Today`, and one `staticText` row per selected day.
- **The grid** is `collectionView`, for swipes.

When a handle is missing, `find <type>` or `tree <name>` shows what is there.

Other commands:

- `kdverify stdout` prints what the app printed since it started. The Classic tab prints
  `Did Select: <date> with N events` from its delegate for every selection.
- `kdverify calendar grant|revoke|reset` sets the app's calendar permission. The system stops the
  app when it changes, so relaunch next.
- `kdverify shot <evidence> <name>` takes a screenshot at once, without the driver.
- `kdverify day <offset>` is described above.

## Evidence

Evidence goes to `.build/verify/evidence/<evidence>/`: `log.txt` with every step, its result and
what it touched, plus the screenshots and trees the steps asked for. A failed step adds
`failure.png` and `failure-tree.txt`. The folder is git-ignored and no command removes it.

What counts as proof:

- Drive the real path. Tap, press and swipe as the recipe in `features/` says; do not reach the
  state through a launch argument when the claim is about the gesture.
- Capture the action and the state it produced: the `tap` line and an `assert-…` or `find` after
  it, in the same log. A final screenshot alone proves little.
- Check a second view of the result where there is one: the `Selected:` label on the Default tab,
  the row list on the SwiftUI tab, `kdverify stdout` on the Classic tab, the date picker's value
  after a scroll.
- For events saved to the calendar, relaunch and check the day still reports them.
- `-sampleEvents` replaces the system calendar on the Classic tab. That is the right baseline for
  layout and selection, and the wrong one for anything about loading or saving events.
- Report a path you could not reach, with the step that failed. Do not count it as verified
  through another path.

Name the evidence folder in your report, and say which recipe and entry points you drove.

## Cleanup

```bash
kdverify cleanup
```

Deletes this checkout's simulator, which ends the app and discards any events saved on it, and
removes the scratch files in `.build/verify/run/`. It finds the simulator by its own name and
touches no other. `kdverify cleanup --all` also removes the builds, so the next launch is cold.
Evidence stays in `.build/verify/evidence/`.

Run it when the work is done, and after a failed attempt you are abandoning.

## Limits

- One simulator per checkout: two worktrees can run side by side, two runs in one checkout cannot.
- Proven on Xcode 27.2 with the iOS 26.5 simulator on Apple silicon. It has not run in CI.
- The app is driven in the simulator only. Nothing here covers a device.
- The driver finds elements through accessibility, so it cannot see colours or shapes. Prove
  styling with a screenshot and look at it.
