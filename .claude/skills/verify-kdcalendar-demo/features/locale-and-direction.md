# Locale and layout direction

Every tab takes its calendar from the device's region, so a Saudi region shows Islamic months. The
Default and SwiftUI tabs also take the region's first weekday and date wording. The Classic tab
pins `en_US` wording and a Sunday start. In a right-to-left interface the app's controls mirror
while the month grid keeps its left-to-right order.

## Sub-features

- `locale-calendar` shows the region's calendar, such as the Islamic one for `ar_SA`.
- `locale-pinned` keeps the Classic tab's wording in `en_US` while its calendar follows the region.
- `direction-mirror` mirrors the buttons and the tab bar in a right-to-left interface.
- `direction-grid` keeps the weekdays and paging left to right in the demo.

## How to get to it (user POV)

- Change the device's region in Settings and open the app.
- Use the app on a device whose language is written right to left.

## Driving it with kdverify

Preconditions:

- `kdverify doctor` passes. Each bullet names its own `relaunch`.
- `kdverify day` prints `en_US` Gregorian dates only. In another locale read the labels with
  `find`.

- **Another region.** Run `KDV_LOCALE=ar_SA kdverify relaunch -tab 1 -sampleEvents`. Steps
  `find staticText:label^=didScrollToMonth`, `find cell:label*=Today` and
  `screenshot locale-ar-sa`. The month reads as an Islamic month, such as `Rajab 1448 AH`, and
  today's label is a date in that calendar.
- **Pinned Classic.** Stay in that locale. Steps `tap button:label=Classic`,
  `find cell:label*=Today`, `find button:label=Date Picker` and `screenshot locale-classic`.
  Classic shows the same Islamic month in `en_US` word order, month before day, as in
  `Saturday, Rajab 3, 1448 AH, Today` where Default reads `Saturday, 3 Rajab 1448 AH, Today`.
- **Right to left.** Run
  `kdverify relaunch -tab 0 -sampleEvents -AppleTextDirection YES -NSForceRightToLeftWritingDirection YES`.
  Step `screenshot direction-rtl`. `Next` is on the left, `Previous` on the right and the tabs run
  from `SwiftUI` to `Classic`, while the weekdays still run Sunday to Saturday from the left.
- **Paging direction.** Stay in that interface, and replace the titles as in
  [Month navigation](./month-navigation.md). Steps `tap button:label=Next`,
  `wait staticText:label=<next month>`, `swipe right collectionView` and
  `wait staticText:label=<this month>`. A swipe to the right still goes back a month.
- **Restore.** Run `kdverify relaunch -tab 0 -sampleEvents` to return to `en_US`, left to right.
- **Proof.** The screenshots are the proof for layout; the `find` lines for the labels.

## Gotchas

- The app is localised in English only, so `KDV_LOCALE` changes the region and its calendar, not
  the language or the direction. Force the direction with the two `-Apple…` arguments.
- No demo tab turns `forceLtr` off, so a mirrored month grid cannot be reached through the demo.
  Report that path as unreachable here; the package tests cover it.
- A pinned `Style.locale` does not pin the calendar. Classic in `ar_SA` is not Gregorian, so
  `kdverify day` labels do not match there either.
- `kdverify doctor` shows the locale the app was started in. A recipe that assumes `en_US` fails in
  any other.
- The first weekday on Default and SwiftUI follows the region. It is Sunday for `en_US`.
