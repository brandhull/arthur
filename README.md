# Arthur

A quick-capture app that organizes data in a table withiin Baserow.io, on Mac, iPhone and iPad.

- Type on the blank canvas and press Save (⌘Return).
- Start a line with "- " for a list. Return twice to leave it.
- It auto-saves every minute and when you leave the app. Until you press Save,
  those updates go to the same Bit.
- The list button (⌘L) shows recent Bits: Edit, Copy, Archive, Delete, and an
  Archive view.
- With no connection, a Bit waits in a queue and sends when you're back online.
- Settings sync between devices through iCloud. Appearance stays per device.

## Setup

In Settings, enter a Baserow database token, the database ID, and pick the
table. The table needs a long-text field `Text`, a "Created on" field
`Created`, and a checkbox `Archived`.

## Building

```bash
brew install xcodegen
xcodegen generate
open Arthur.xcodeproj
```

Schemes: `Arthur-Mac` and `Arthur-iOS`. Package tests: `swift test --package-path ArthurKit`.

## History

`SCOPE.md` and `CHANGELOG.md` record how Arthur got here. The full app (tasks,
reflection, Craft, Emerson, ArthurBar) is tagged `full-app-1.9.0`.
