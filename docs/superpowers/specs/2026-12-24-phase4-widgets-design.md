# Phase 4: Return Soon widget

**Why:** a return deadline is only useful if you see it before it passes. The widget shows the next ones without opening the app.

## What it does
- One widget, **Return Soon**, on iPhone, iPad and Mac: small (the next return), medium (up to 3) and large (up to 7, fewer with larger text). On iPhone and iPad also the Lock Screen: circular, rectangular and inline.
- Each return shows the store and "Last day" or "N days left"; larger sizes also show the date. Further returns are counted ("+2 more").
- It lists exactly what the app's Return Soon section lists: open returns whose last day hasn't passed, soonest first.
- Tapping a return opens that receipt. Tapping an empty widget opens the app.
- With no returns: "No returns coming up". Before the app has ever run: "Open Receipt Saver to get started".
- Store names are marked privacy-sensitive, so the system can hide them on a locked device. Totals are never shared or shown.

## Approaches
1. **The app writes a small summary file into the App Group (chosen).** Only the app changes receipts, so the file is current whenever it matters. The database stays where it is.
2. Move the SwiftData store and images into the App Group, as the Phase 1 roadmap assumed. The widget could then query anything, but every user's data goes through a one-time move that can fail, and two processes open one database. Not worth it for a list of names and dates.
3. Have the widget keep its own store: duplicates data and has the same App Group need.

## How
- `ReceiptGlance` (package, no dependencies): `ReturnsSnapshot` (id, store and return-by date), its file format, what is due on a given day, when to redraw, and receipt links. Linked by the app and the extension.
- `ReceiptStore.returnsSnapshot(now:calendar:)` builds it.
- `WidgetUpdater` (app) rewrites the file after changes and on activation, and reloads the widget when the contents differ and on every activation (a time zone change makes planned countdowns wrong).
- `ReceiptStore.changes` allows one consumer, so `AppModel` reads it and passes each change to Spotlight and the widget.
- The timeline has one entry now and one at each coming midnight (up to 14), so countdowns stay right without the app running.
- The SwiftData store is pinned to the app's own folder (`groupContainer: .none`). SwiftData's default moves it into any App Group the app has.
- On the Mac, App Groups need a development certificate, so Mac builds are no longer signed ad hoc.
- App Group: `group.dev.cwmchapman.ReceiptSaver`, in both targets.

## Not included
Choosing what the widget shows, marking a return done from the widget, thumbnails, the share extension.
