# Receipt Saver — Phase 2 Design: System Polish

Date: 2026-12-21. Builds on `2026-12-20-receipt-saver-design.md` (the main spec) and the merged Phase 1.

## Intent

Get to a receipt, or start saving one, without opening the app and hunting. The case that matters most is standing at a return counter: say or type the store's name and be looking at the receipt, with its barcode one tap away.

Phase 2 adds three ways in:

1. A **Control Center button** that starts a scan.
2. A **Find Receipt** action for Siri and Shortcuts.
3. Receipts in **Spotlight** (system search).

## Goals

- Find Receipt with a search phrase opens the matching receipt directly when exactly one receipt matches, and the filtered list otherwise (user's decision).
- Shortcuts also offers an "Open Receipt" action with a receipt picker.
- Searching the system for a store name, an item printed on a receipt, a tag or a note finds the receipt; choosing the result opens that receipt in the app.
- The Spotlight index stays correct as receipts are added, read, edited, imported and deleted, with no step the user has to take.
- A Control Center button starts a scan on iPhone and iPad, and opens the importer on the Mac, exactly as the existing Scan Receipt action does.
- Everything works on iPhone, iPad and Mac, signed with the free developer account.

## Non-goals

- Siri answering in place ("your Target receipt was $42.10") without opening the app.
- Siri phrases that name a specific receipt ("Open my Target receipt in Receipt Saver" as a single registered phrase). Find Receipt takes the store name as its search phrase instead.
- An in-app switch for Spotlight. The system's own per-app search setting covers it.
- Home Screen widgets, the share extension, anything that needs App Groups or a paid account.
- The Phase 1 parked bugs (listed under "Phase 1 leftovers" below). None sits in code this phase changes, so they stay parked.

## Anti-goals

- **A stale index.** A deleted receipt that still shows in Spotlight, or an edited store name that Spotlight doesn't know, is worse than no Spotlight at all.
- **Receipt content leaving the device by this app's doing.** The app writes only to the on-device system index and makes no network calls for this. Indexing through `IndexedEntity` also makes receipts known to Siri and Apple Intelligence as app content; the main spec asks for exactly that integration, so it is accepted. What the system then does with it is governed by the user's own Siri and Apple Intelligence settings. (My reading of the main spec; flagged for the user.)
- **A second way of searching.** Find Receipt must match exactly what the app's own search field matches, or the two will disagree.
- **Slowing down capture.** Indexing never delays saving or reading a receipt.

## Constraints

- Free developer account: no App Groups, so the Control Center extension shares no data with the app. It may only ask the app to open and scan.
- iOS 27 / iPadOS 27 / macOS 27, Swift 6, SwiftUI, first-party frameworks only.
- Multi-window: requests from outside the app are one-shot values on `AppModel` that the active window consumes (`requestedSelection`, `scanRequested`). New requests follow the same pattern.
- All writes to receipts go through `ReceiptStore`.
- All user-facing text is in the String Catalogs. Catalog syncs must use build output from both the iOS and the macOS build, or Mac-only keys are dropped.
- APIs confirmed present in the installed 27.3 SDKs: `IndexedEntity`, `CSSearchableIndex.indexAppEntities` / `deleteAppEntities`, `OpenIntent`, `EntityStringQuery`, and `ControlWidget` / `ControlWidgetButton` (iOS 18+, macOS 26+).

## Approaches

The one real choice is how the Spotlight index is kept current.

**A. The store announces changes; one indexer listens; a full pass at launch (picked).** `ReceiptStore` is the single place every write goes through, so it publishes "these receipt ids changed" and "these were deleted". A single indexer in the app listens and updates Spotlight. A full re-index runs in the background shortly after each launch, so anything missed (a crash, a cleared system index, an older build) heals itself. Cost: one new seam on the store.

**B. Each screen tells the indexer after it writes.** No change to the store, but every current and future write site has to remember. One forgotten call is a stale index, which is the first anti-goal. Rejected.

**C. Full re-index only, at launch and when the app goes to the background.** Simplest, but a receipt scanned a minute ago isn't findable until the app has been backgrounded, and every pass rewrites everything. Rejected as the only mechanism; kept as the safety net inside A.

For Find Receipt, the alternatives were always showing the filtered list (one extra tap in the common case) and answering without opening the app (can't show a barcode). The user chose opening the receipt on a single match.

## Design

### The receipt, as the system sees it

A `ReceiptEntity` in the app target (`ReceiptSaver/Intents/`), identified by the receipt's UUID.

- **Shown as:** title is the store name, or "Receipt" when there is none. Subtitle is the purchase date and total, each left out when missing. The first page's thumbnail is the image when it can be had cheaply; otherwise the `doc.text` symbol.
- **Lookup by id**, for the system resolving a saved or tapped receipt. Ids that no longer exist are simply left out.
- **Lookup by text**, for pickers and Find Receipt. Uses the same matching as the app's search field (`ReceiptSearch`), over all receipts in both collections, newest purchase first.
- **Suggestions** for the Shortcuts picker: the 10 most recent receipts.

The store gains a search method that returns plain records, so the matching runs where the data is and stays under the package's tests: `search(text:limit:)`, built on `ReceiptSearch.Matcher`. Empty or whitespace-only text returns nothing.

### Open Receipt

An `OpenIntent` whose target is a `ReceiptEntity`. It brings the app forward and sets `AppModel.requestedSelection`, the same path a tapped reminder takes. A receipt deleted in the meantime shows the existing "Receipt Not Found" view.

This is also what runs when someone chooses a receipt in Spotlight.

### Find Receipt

- **Asks for:** one piece of text, "Search". When run by voice without it, Siri asks "Which receipt?".
- **Does:** searches with the store's search method, then brings the app forward.
  - Filler words ("the", "my", "receipt" and the like) count only when the store name, tags or notes contain them, not the recognized text. If the phrase as given then matches nothing, it is tried once more without them, because people answer "Which receipt?" with "the Target receipt". The search field then shows the shortened phrase, so the app's own search still agrees with the result.
  - Exactly one match: opens that receipt (`requestedSelection`).
  - Several matches, or none: opens the list with the search field filled in. With none, the list shows its existing no-results state. (My call for the none case: seeing the search you asked for is clearer than a spoken "nothing found" with the app closed.)
- **New one-shot request:** `AppModel.requestedSearch: String?`. The active window consumes it by switching the sidebar to All, clearing the selection, and setting the filter text. The search field must visibly show the text.
- **Shortcut:** added to `ReceiptShortcuts` with phrases along the lines of "Find a receipt in Receipt Saver" and "Search Receipt Saver", short title "Find Receipt", symbol `magnifyingglass`. Exact phrases are the builder's call.

### Spotlight

**What's indexed per receipt** (all on-device):

| Spotlight field | From |
|---|---|
| Title | Store name, or "Receipt" |
| Description | Purchase date, total, and "Return by …" while the return status is open and the date hasn't passed |
| Searchable text | The receipt's full recognized text, plus notes |
| Keywords | Tag names, plus the word "receipt" so "Target receipt" matches |
| Thumbnail | First page thumbnail, when available |
| Dates | Purchase date as the content date |

**Keeping it current (approach A):**

- `ReceiptStore` publishes change events: a set of changed ids, or a set of deleted ids. Only receipts whose values really changed are announced. Every method that changes receipts must publish, including bulk ones (tag rename and removal, return-window changes that touch many receipts, archive import). How the store exposes this (an async stream, a callback) is the builder's call; it must not make the package depend on Spotlight.
- A `SpotlightIndexer` in the app listens. Changed ids are re-read from the store and indexed; deleted ids are removed. Events arriving close together are batched. All index work, the full pass included, runs one job at a time in order, so a receipt deleted during a full pass can't be put back.
- **Full pass:** a few seconds after each launch, and on the first time the app becomes active on a new calendar day (so a "Return by" line whose date has passed is dropped; my call), off the launch path and at low priority, the indexer re-indexes every receipt in batches and removes index entries whose receipts no longer exist. A household has thousands of receipts at most, so this is cheap.
- A receipt is indexed as soon as it's saved, with whatever it has, and again when reading finishes. An unread receipt is findable only as "Receipt" by date until then.
- Indexing failures are logged and never shown to the user; the next full pass retries.
- If storage failed to open and the app is running on temporary in-memory storage, nothing is indexed.

### Control Center button

- A new widget-extension target, `ReceiptSaverControls`, bundle id `dev.cwmchapman.ReceiptSaver.Controls`, for iOS and macOS. It holds one control: a button titled "Scan Receipt" with the `doc.viewfinder` symbol, which runs the existing `ScanReceiptIntent`.
- `ScanReceiptIntent` is compiled into both the app and the extension. It already declares that it runs in the foreground, so the system opens the app and runs it there, where it sets `scanRequested`. The extension's copy can't reference `AppModel`; how the shared file is arranged so both targets compile is the builder's call. No data is shared.
- The same control can be put on the Lock Screen and the Action button; that comes free and needs no extra work.
- **Signing risk:** the extension needs its own app identifier under the personal team. The main spec asks the builder to verify this signs with a free account; only installing on a real iPhone proves it, so the user does that right after the extension is built, before the rest of the phase. If it won't sign, stop and bring that back to the user rather than working around it.
- Adding the target means editing the Xcode project. The builder may do it the way Phase 1 created the project; if that proves fragile, the user adds the target in Xcode and the builder fills it in.

## Phase 1 leftovers

Parked at the end of Phase 1 and not part of this phase. Listed so the builder knows they are known, and doesn't fix or build on them by accident:

- Archive import: a copy error after a receipt imported successfully counts it as failed.
- A receipt whose page images are all missing is marked as read, but blank. "Read Receipt Again" recovers it.
- A receipt whose pages all fail to read is retried once per launch and has its modified time bumped each time. In this phase that means one extra change event per launch for such a receipt, which is harmless.
- Mac: dragging a receipt out of the list may interfere with click and multi-select; unchecked.
- Totals with three decimal places misparse when edited.
- Per-receipt reminder rescheduling ignores the 30-receipt cap between full reconciles.
- Imported receipts that were never read wait for the next activation.
- `ReceiptEditView` still takes the live model.

## Left to the builder

- File layout under `ReceiptSaver/Intents/` and the extension's folder.
- The shape of the store's change events and the indexer's batching.
- Where the pure text formatting (title, subtitle, description) lives so it can be tested; the package is preferred, since the app has no test target.
- Thumbnail handling for the entity and the index.
- Exact Siri phrases and dialog wording.

## Testing

- **Package tests (automated):** store search (matches the same cases as `ReceiptSearch`, ordering, limit, empty text); change events fired by every saving method, including the bulk ones and delete; any formatting moved into the package.
- **Builds:** both `xcodebuild` builds succeed with no new warnings; `swift test` passes.
- **By hand on a device (the user):**
  - Control Center: add the button, tap it with the app closed and with it open; scanner appears. Same on the Mac (importer appears).
  - The extension installs with the free account.
  - Find Receipt from Shortcuts and by voice: one match opens the receipt; several open the filtered list with the search field filled; none shows the empty list.
  - Open Receipt in Shortcuts shows the picker with recent receipts and search.
  - Spotlight: a store name, a word printed on a receipt, and a tag each find the receipt; tapping opens it, including from a cold start.
  - Edit a store name, then search the new and the old name. Delete a receipt, then search for it.
  - Import an archive, then search for an imported receipt.
