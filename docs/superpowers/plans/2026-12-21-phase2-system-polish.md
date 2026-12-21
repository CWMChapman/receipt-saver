# Receipt Saver — Phase 2 (System Polish) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a Control Center button that starts a scan, a Find Receipt action for Siri and Shortcuts, and receipts in Spotlight, on iPhone, iPad and Mac.

**Architecture:** `ReceiptStore` gains search methods and a stream of change events, emitted from its single `save()` so no write site can forget. The app target gains a `ReceiptEntity` (App Intents), two intents that reuse the existing one-shot request pattern on `AppModel`, and a `SpotlightIndexer` that listens to the store's stream. A new widget-extension target holds one Control Center control that runs the existing `ScanReceiptIntent`; it shares no data with the app.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, App Intents, Core Spotlight, WidgetKit (controls), Swift Testing. No third-party dependencies.

**Spec:** `docs/superpowers/specs/2026-12-21-phase2-system-polish-design.md` (builds on `docs/superpowers/specs/2026-12-20-receipt-saver-design.md`).

## Global Constraints

- **Deployment targets:** iOS 27.0, iPadOS 27.0, macOS 27.0. Swift language mode 6, strict concurrency. The app target's default actor isolation is `MainActor`.
- **Free developer account:** no App Groups, no iCloud. The extension shares no data with the app.
- **No third-party dependencies.**
- **Writes:** all writes to receipts go through `ReceiptStore`. The package (`ReceiptKit`) must not import Core Spotlight or App Intents.
- **Requests from outside the app** are one-shot values on `AppModel`, consumed by the active window in `WindowState.consumeRequests(from:)`.
- **One search:** Find Receipt and the entity picker match with `ReceiptSearch.Matcher`, the same code as the app's search field.
- **Indexing never blocks capture** and never shows an error to the user; failures are logged with `Logger`.
- **Nothing is indexed** when the app runs on its in-memory fallback storage, or in previews (`SampleData`).
- **All user-facing text** is in String Catalogs. Catalog syncs must use build output from both the iOS and the macOS build, or Mac-only keys are dropped.
- **Phase 1 leftovers** listed in the spec stay untouched.
- **Verification commands** (run from the repo root):
  - `swift test --package-path Packages/ReceiptKit` — all tests pass.
  - `xcodebuild -scheme ReceiptSaver -destination 'generic/platform=iOS Simulator' build` — `** BUILD SUCCEEDED **`, no new warnings.
  - `xcodebuild -scheme ReceiptSaver -destination 'platform=macOS' build` — `** BUILD SUCCEEDED **`, no new warnings.

## Review Focus

1. **Find Receipt run with an empty or all-spaces phrase** opens the full list with an empty search field; it never opens an arbitrary receipt. *(Task 3 test `findEmptyTextShowsList`.)*
2. **A receipt that no longer exists** (stale Spotlight hit, an old saved shortcut) resolves to nothing and never crashes; the app shows "Receipt Not Found". *(Task 3 test `recordsForIDsSkipsMissing`.)*
3. **A bulk write** (renaming a tag on many receipts) announces every affected receipt, so none keeps its old tag in Spotlight. *(Task 2 test `renameTagEmitsEveryAffectedID`.)*
4. **A write that changes nothing** (renaming a tag no receipt has) announces nothing, so idle operations don't churn the index. SwiftData counts assigning an equal value as a change, so writers must compare first. *(Task 2 tests `noChangeNoEvent`, `sameReturnWindowEmitsNothing`, `recomputeEmitsOnlyChangedReceipts`.)*
5. **A receipt with no store, date or total** (a blank or unread scan) still gets a title and an empty subtitle, and is indexed. *(Task 3 test `summaryForBlankReceipt`.)*
6. **A receipt deleted while a full pass is running** does not come back in Spotlight. All index work runs through one serial queue. *(Task 6, code review and Step 4.)*
7. **A spoken phrase with filler words** ("the Target receipt") finds the Target receipt. *(Task 3 test `findDropsFillerWords`.)*

---

## File Structure

| Path | Target | Responsibility |
|---|---|---|
| `Shared/ScanReceiptIntent.swift` (moved from `ReceiptSaver/Intents/`) | app + extension | The Scan Receipt intent and the `ScanRequest` seam |
| `ReceiptSaverControls/ReceiptSaverControlsBundle.swift` | extension | `@main` widget bundle |
| `ReceiptSaverControls/ScanReceiptControl.swift` | extension | The Control Center button |
| `ReceiptSaverControls/Localizable.xcstrings` | extension | The extension's strings |
| `Packages/ReceiptKit/Sources/ReceiptCore/ReceiptChange.swift` | package | The change event type |
| `Packages/ReceiptKit/Sources/ReceiptCore/ReceiptStore.swift` | package | Emits changes from `save()`; search methods |
| `Packages/ReceiptKit/Sources/ReceiptCore/ReceiptSummary.swift` | package | Pure text for titles, subtitles, searchable text |
| `ReceiptSaver/Intents/ReceiptEntity.swift` | app | The entity, its query, its Spotlight attributes |
| `ReceiptSaver/Intents/OpenReceiptIntent.swift` | app | Open Receipt |
| `ReceiptSaver/Intents/FindReceiptIntent.swift` | app | Find Receipt |
| `ReceiptSaver/Intents/ReceiptShortcuts.swift` | app | Adds the Find Receipt shortcut |
| `ReceiptSaver/SpotlightIndexer.swift` | app | Keeps the Spotlight index current |
| `ReceiptSaver/AppModel.swift`, `WindowState.swift`, `Views/RootSplitView.swift`, `ReceiptSaverApp.swift` | app | `requestedSearch`, indexer ownership, wiring |

---

### Task 1: Control Center button, and prove it signs

This goes first because it is the only part that can fail for a reason outside the code (free-account signing). If Step 6 or Step 8 fails on signing, stop and report to the user; do not work around it. A build alone doesn't prove it: only installing on a real iPhone does, so Step 8 comes before Task 2.

**Files:**
- Move: `ReceiptSaver/Intents/ScanReceiptIntent.swift` → `Shared/ScanReceiptIntent.swift`
- Create: `ReceiptSaverControls/ReceiptSaverControlsBundle.swift`, `ReceiptSaverControls/ScanReceiptControl.swift`, `ReceiptSaverControls/Localizable.xcstrings`
- Modify: `ReceiptSaver.xcodeproj/project.pbxproj`, `ReceiptSaver/ReceiptSaverApp.swift`

**Interfaces:**
- Produces: `enum ScanRequest { @MainActor static var handler: @MainActor () -> Void }` in `Shared/ScanReceiptIntent.swift`. `ScanReceiptIntent.perform()` calls `ScanRequest.handler()` and no longer names `AppModel`.

- [ ] **Step 1:** Add the target `ReceiptSaverControls` to the project: a widget extension (`com.apple.product-type.app-extension`, extension point `com.apple.widgetkit-extension`), bundle id `dev.cwmchapman.ReceiptSaver.Controls`, platforms `iphoneos iphonesimulator macosx`, deployment targets 27.0, Swift 6, the same development team and automatic signing as the app, app sandbox on for macOS, generated Info.plist. Embed it in the app (Embed Foundation Extensions) and make the app depend on it. The project uses synchronized folder groups (`objectVersion = 77`): `ReceiptSaverControls/` belongs to the extension, and the new top-level `Shared/` belongs to both targets. If hand-editing the project proves fragile, stop and ask the user to add the target in Xcode with these settings.
- [ ] **Step 2:** Move `ScanReceiptIntent.swift` into `Shared/`, add `ScanRequest` with a default handler that does nothing, and have `perform()` call it. Keep `supportedModes = .foreground`, the title and the description unchanged. Its strings must resolve in both bundles.
- [ ] **Step 3:** In `ReceiptSaverApp.init`, before anything else, set `ScanRequest.handler = { AppModel.shared.scanRequested = true }`.
- [ ] **Step 4:** Write `ScanReceiptControl: ControlWidget` with kind `dev.cwmchapman.ReceiptSaver.Controls.scan`: a `StaticControlConfiguration` holding a `ControlWidgetButton(action: ScanReceiptIntent())` labelled "Scan Receipt" with the `doc.viewfinder` symbol, display name "Scan Receipt", description "Opens Receipt Saver and starts scanning a receipt." `ReceiptSaverControlsBundle` is the `@main` `WidgetBundle` containing it.
- [ ] **Step 5:** Run both `xcodebuild` verification commands. Expected: `** BUILD SUCCEEDED **`, and the built app contains `PlugIns/ReceiptSaverControls.appex` (iOS) and `Contents/PlugIns/ReceiptSaverControls.appex` (macOS).
- [ ] **Step 6: Signing check.** Run `xcodebuild -scheme ReceiptSaver -destination 'generic/platform=iOS' -allowProvisioningUpdates build`. Expected: `** BUILD SUCCEEDED **`. A provisioning or signing error naming the extension means the free account won't sign it: stop and report the exact error.
- [ ] **Step 7:** Commit: "Control Center: Scan Receipt control in a widget extension".
- [ ] **Step 8: Device check (the user).** Stop and ask the user to do these, and wait for the result before Task 2:
  - Run the app on the iPhone from Xcode. It installs with the extension.
  - Add "Scan Receipt" to Control Center and tap it with the app closed, then with it open. The scanner appears both times.
  - On the Mac, add the control and click it with a window open, then with the app running but no window open. The importer appears both times. Nothing in the app opens a window for a pending request today, so if the no-window case fails, fix it here (open the main window when a request arrives and no window exists) and commit separately. The same path serves Open Receipt and Find Receipt.

### Task 2: The store announces changes

**Files:**
- Create: `Packages/ReceiptKit/Sources/ReceiptCore/ReceiptChange.swift`
- Modify: `Packages/ReceiptKit/Sources/ReceiptCore/ReceiptStore.swift`
- Test: `Packages/ReceiptKit/Tests/ReceiptCoreTests/ReceiptChangeTests.swift`

**Interfaces:**
- Produces:
  - `public enum ReceiptChange: Sendable, Equatable { case changed(Set<UUID>); case deleted(Set<UUID>) }`
  - `public nonisolated let changes: AsyncStream<ReceiptChange>` on `ReceiptStore`. One consumer; unbounded buffer, so events sent before the consumer starts are kept.

- [ ] **Step 1: Write the failing tests.** Each builds a store (copy `withStore` and `makePage` from `ReceiptStoreTests.swift`), performs writes, then reads events from `store.changes` with an iterator. To assert "no further event", perform a final known write and check it is the next event.
  - `createEmitsChanged`: `createReceipt` → next event is `.changed([id])`.
  - `editEmitsChanged`: after create, `applyUserEdits` setting `merchantName` to `"Target"` → `.changed([id])`.
  - `deleteEmitsDeleted`: after create, `delete(id)` → `.deleted([id])`.
  - `renameTagEmitsEveryAffectedID`: three receipts, two tagged `"HSA"`; `renameTag("HSA", to: "Health")` → one `.changed` event whose set is exactly those two ids.
  - `noChangeNoEvent`: after one create (consume its event), `renameTag("Nope", to: "Other")`, then `setTags(["A"], on: id)` → the next event is `.changed([id])` from `setTags`, with nothing before it.
  - `importRecordEmitsChanged`: `importRecord` of a record with a fresh id → `.changed([thatID])`.
  - `sameReturnWindowEmitsNothing`: a "Target" receipt with a purchase date; `setReturnWindow(days: 30, ...)` (consume its event), the same call again, then `setTags(["A"], on: id)` → the next event is the `setTags` one, and the receipt's `modifiedAt` did not move on the repeated call.
  - `recomputeEmitsOnlyChangedReceipts`: two receipts from stores with policies, one already holding the right return-by and one not (import it verbatim without one); `recomputeReturnByForAll()` → one `.changed` event holding only the second id.
  - `policyOnlySaveEmitsNothing`: `importPolicy` of a new policy, then `setTags(["A"], on: id)` → next event is the `setTags` one.
- [ ] **Step 2:** Run `swift test --package-path Packages/ReceiptKit --filter ReceiptChangeTests`. Expected: FAIL to compile (`changes` missing).
- [ ] **Step 3:** Implement. In the private `save()`, before `modelContext.save()`, collect the ids of inserted and changed `Receipt` models (as `changed`) and of deleted `Receipt` models (as `deleted`) from the context's pending changes; after a successful save, yield `.changed` then `.deleted`, each only if non-empty. A failed save rolls back and yields nothing. Also change the private `apply(days:to:)`: it assigns `returnByDate` and `returnStatus` only when the new value differs, and returns whether anything did (SwiftData reports a same-value assignment as a change). `setReturnWindow` then stops bumping `modifiedAt` on receipts it didn't alter, which matches its siblings. In `recomputeReturnBy`, clear `returnByDate` only when it isn't already nil. No other method changes.
- [ ] **Step 4:** Run the same command, then the whole package suite. Expected: PASS, including every existing test.
- [ ] **Step 5:** Commit: "ReceiptStore: announce changed and deleted receipts".

### Task 3: Store search and summary text

**Files:**
- Create: `Packages/ReceiptKit/Sources/ReceiptCore/ReceiptSummary.swift`
- Modify: `Packages/ReceiptKit/Sources/ReceiptCore/ReceiptStore.swift`
- Test: `Packages/ReceiptKit/Tests/ReceiptCoreTests/ReceiptFindTests.swift`, `ReceiptSummaryTests.swift`

**Interfaces:**
- Produces, on `ReceiptStore`:
  - `public func search(text: String, limit: Int) async throws -> [ReceiptRecord]`
  - `public func recentRecords(limit: Int) async throws -> [ReceiptRecord]`
  - `public func records(for ids: [UUID]) async throws -> [ReceiptRecord]` (missing ids skipped, input order kept)
  - `public func allReceiptIDs() async throws -> Set<UUID>`
  - `public func find(text: String) async throws -> FindResult`
  - `public enum FindResult: Sendable, Equatable { case open(UUID); case list(String) }`
- Produces, `public enum ReceiptSummary`:
  - `static func subtitle(for record: ReceiptRecord, locale: Locale, timeZone: TimeZone) -> String`
  - `static func showsReturnBy(_ record: ReceiptRecord, now: Date, calendar: Calendar) -> Bool`
  - `static func searchableText(for record: ReceiptRecord) -> String`
  - `static func keywords(for record: ReceiptRecord) -> [String]`

Ordering everywhere: newest first by `purchaseDate ?? createdAt`. `search` matches with `ReceiptSearch.Matcher(filter: ReceiptFilter(text: text), now: .now)` over every receipt in both collections. Text that is empty after trimming whitespace matches nothing.

`find` tries the trimmed text first. Its filler words (whole words, ignoring case: "a", "an", "the", "my", "from", "for", "receipt", "receipts") count only on receipts that have them in the store name, tags or notes, never in the recognized text, since many receipts print "keep this receipt". If that leaves nothing, it drops the filler words and tries once more. If the shortened text is empty or unchanged, there is no second try. If the second try matches, the result is `.open`, or `.list` with the shortened text, so the search field shows exactly what produced the list. If it matches nothing either, the result is `.list` with the original trimmed text. `search` itself never drops words. The list is English only, like the app's phrases.

- [ ] **Step 1: Write the failing tests.** Seed receipts with `createReceipt` then `applyUserEdits`.
  - `searchMatchesLikeTheApp`: receipts "Target" ($42.10) and "Costco" ($12.00); `search(text: "target", limit: 10)` returns only Target; `search(text: "42.10", limit: 10)` returns only Target.
  - `searchNewestFirstAndLimited`: three "Target" receipts dated 2026-01-01, 2026-03-01, 2026-02-01; `search(text: "Target", limit: 2)` returns March then February.
  - `searchEmptyTextReturnsNothing`: `search(text: "   ", limit: 10)` is empty.
  - `recentRecordsNewestFirst`: `recentRecords(limit: 2)` on the same three returns March then February.
  - `recordsForIDsSkipsMissing`: `records(for: [idB, UUID(), idA])` returns exactly B then A.
  - `findSingleMatchOpens`: one "Costco" receipt among others → `find(text: " costco ")` is `.open(costcoID)`.
  - `findSeveralShowsList`: two "Target" receipts → `find(text: "Target")` is `.list("Target")`.
  - `findNoneShowsList`: `find(text: "Nowhere")` is `.list("Nowhere")`.
  - `findDropsFillerWords`: one "Costco" and two "Target" receipts, none with recognized text → `find(text: "my Costco receipt")` is `.open(costcoID)`; `find(text: "the Target receipt")` is `.list("Target")`.
  - `findKeepsFillerWordsThatMatch`: one receipt named "The Home Depot" and one named "Home Depot" → `find(text: "The Home Depot")` opens the first.
  - `findOnlyFillerWordsShowsList`: a "Target" receipt without recognized text → `find(text: "my receipt")` is `.list("my receipt")`.
  - `findEmptyTextShowsList`: `find(text: "  ")` is `.list("")`.
  - `summarySubtitle`: record with purchase date 2026-12-03 and total 42.10 USD, `Locale(identifier: "en_US")`, UTC → `"Dec 3, 2026 · $42.10"`. With no total → `"Dec 3, 2026"`.
  - `summaryForBlankReceipt`: a freshly created, unread receipt → `subtitle` is `""`, `searchableText` is `""`, `keywords` is `["receipt"]`.
  - `returnByShownOnlyWhileOpenAndNotPassed`: status `.open` and return-by today → true; return-by yesterday → false; status `.returned` with a future date → false; no return-by → false.
  - `searchableTextJoinsTextAndNotes`: recognized text `"MILK 2.99"` and notes `"gift"` → `"MILK 2.99\ngift"`.
  - `keywordsAreTagsPlusReceipt`: tags `["HSA", "Tax"]` → `["HSA", "Tax", "receipt"]`.
- [ ] **Step 2:** Run `swift test --package-path Packages/ReceiptKit --filter "ReceiptFindTests|ReceiptSummaryTests"`. Expected: FAIL to compile.
- [ ] **Step 3:** Implement. `subtitle` uses the abbreviated date style and the record's `currencyCode`, joined with `" · "`. The words "Receipt" and "Return by" are not produced here; the app owns localized strings.
- [ ] **Step 4:** Run the same command, then the whole package suite. Expected: PASS.
- [ ] **Step 5:** Commit: "ReceiptStore: search, find and summary text for system integrations".

### Task 4: Receipt entity and Open Receipt

**Files:**
- Create: `ReceiptSaver/Intents/ReceiptEntity.swift`, `ReceiptSaver/Intents/OpenReceiptIntent.swift`
- Modify: `ReceiptSaver/Localizable.xcstrings`

**Interfaces:**
- Consumes: Task 3's `search`, `recentRecords`, `records(for:)`, `ReceiptSummary`; `AppModel.shared.store`, `AppModel.shared.imageStore`, `AppModel.shared.requestedSelection`.
- Produces:
  - `struct ReceiptEntity: AppEntity, IndexedEntity` with `let id: UUID`, `init(_ record: ReceiptRecord)`, `static let defaultQuery = ReceiptEntityQuery()`.
  - `struct ReceiptEntityQuery: EntityStringQuery` (`entities(for:)`, `entities(matching:)`, `suggestedEntities()`).
  - `struct OpenReceiptIntent: OpenIntent` with `@Parameter(title: "Receipt") var target: ReceiptEntity`.

- [ ] **Step 1:** Write `ReceiptEntity`. Type name "Receipt". Two properties for Shortcuts: `store: String?` (title "Store") and `purchaseDate: Date?` (title "Date"). Display: title is the store name or the localized "Receipt"; subtitle is `ReceiptSummary.subtitle` with the current locale and time zone; image is the receipt's `thumbnail.heic` (`ImageStore.thumbnailURL(for:)`) when the file exists, else the `doc.text` symbol.
- [ ] **Step 2:** Give it `attributeSet`, starting from `defaultAttributeSet`: title as above; `contentDescription` is the subtitle, plus a localized "Return by <date>" when `ReceiptSummary.showsReturnBy` is true; `textContent` is `ReceiptSummary.searchableText`; `keywords` is `ReceiptSummary.keywords`; `contentCreationDate` is the purchase date; thumbnail from the same file when it exists.
- [ ] **Step 3:** Write `ReceiptEntityQuery`: `entities(for:)` uses `records(for:)`; `entities(matching:)` uses `search(text:limit: 25)`; `suggestedEntities()` uses `recentRecords(limit: 10)`.
- [ ] **Step 4:** Write `OpenReceiptIntent`: title "Open Receipt", description "Opens a receipt in Receipt Saver.", foreground mode. `perform()` on the main actor sets `AppModel.shared.requestedSelection = target.id`.
- [ ] **Step 5:** Sync `Localizable.xcstrings` from both platforms' build output. Run both `xcodebuild` verification commands. Expected: `** BUILD SUCCEEDED **`, no new warnings, and App Intents metadata lists `OpenReceiptIntent` and `ReceiptEntity`.
- [ ] **Step 6:** Commit: "Receipt entity and Open Receipt intent".

### Task 5: Find Receipt

**Files:**
- Create: `ReceiptSaver/Intents/FindReceiptIntent.swift`
- Modify: `ReceiptSaver/AppModel.swift`, `ReceiptSaver/WindowState.swift`, `ReceiptSaver/Views/RootSplitView.swift`, `ReceiptSaver/Intents/ReceiptShortcuts.swift`, `ReceiptSaver/AppShortcuts.xcstrings`, `ReceiptSaver/Localizable.xcstrings`

**Interfaces:**
- Consumes: Task 3's `find(text:) -> FindResult`.
- Produces: `AppModel.requestedSearch: String?` (a one-shot request, documented beside `requestedSelection`); `struct FindReceiptIntent: AppIntent` with `@Parameter(title: "Search") var searchText: String`.

- [ ] **Step 1:** Add `requestedSearch` to `AppModel`. In `WindowState.consumeRequests(from:)`, consume it: clear it on the app, set `sidebarSelection = .all`, `selection = nil`, `filter.text` to the text. In `RootSplitView`, add `.onChange(of: app.requestedSearch) { consumeRequests() }`.
- [ ] **Step 2:** Write `FindReceiptIntent`: title "Find Receipt", description "Finds a receipt by store, item, tag or amount and opens it in Receipt Saver.", foreground mode, parameter prompt "Which receipt?". `perform()` on the main actor calls `AppModel.shared.store.find(text: searchText)`; `.open(id)` sets `requestedSelection`, `.list(text)` sets `requestedSearch`. If `find` throws, log it and set `requestedSearch` to the trimmed text. The filler-word retry lives in `find`; the intent adds no matching of its own.
- [ ] **Step 3:** Add an `AppShortcut` for it in `ReceiptShortcuts`: phrases "Find a receipt in \(.applicationName)", "Find receipt in \(.applicationName)", "Search \(.applicationName)"; short title "Find Receipt"; symbol `magnifyingglass`. Update `AppShortcuts.xcstrings`.
- [ ] **Step 4:** Sync `Localizable.xcstrings` from both platforms. Run both `xcodebuild` verification commands. Expected: `** BUILD SUCCEEDED **`, no new warnings.
- [ ] **Step 5 (Simulator):** Launch the app with sample receipts, run Find Receipt from the Shortcuts app with a phrase matching several receipts, and confirm the list is filtered and the search field shows the phrase; with a phrase matching one, the receipt opens. If the search field stays empty while the list is filtered, fix the binding before committing.
- [ ] **Step 6:** Commit: "Find Receipt intent and shortcut".

### Task 6: Spotlight indexer

**Files:**
- Create: `ReceiptSaver/SpotlightIndexer.swift`
- Modify: `ReceiptSaver/AppModel.swift`

**Interfaces:**
- Consumes: `ReceiptStore.changes`, `records(for:)`, `allReceiptIDs()`, `ReceiptEntity.init(_:)`.
- Produces:
  - `@MainActor final class SpotlightIndexer` with `init(store: ReceiptStore, stateURL: URL, index: CSSearchableIndex = .default())`, `func start()`, `func runFullPass() async`.
  - `AppModel.init(modelContainer:imageStore:launchError:indexesSpotlight: Bool = false)`; `makeShared()` passes `true` only on the persistent-storage path. `SampleData` and the in-memory fallback keep the default.

Behaviour to build:

- **One serial queue.** Every operation that touches the index or the state file (a flush of changed ids, a delete, one batch of a full pass) is a job on a single first-in-first-out queue, and each job finishes, awaits included, before the next starts. `@MainActor` alone doesn't give this, because other work runs at each `await`. Each indexing job reads its records from the store inside the job, never earlier. So a receipt deleted before the read isn't indexed, and one deleted after it has its delete job queued behind and is removed. A full pass queues its batches one at a time, so changes and deletes get in between.
- `start()` (idempotent) consumes `store.changes` in one long-lived task. `.changed` ids are collected and flushed 500 ms after the last event: re-read with `records(for:)`, indexed with `indexAppEntities` in batches of 100. Ids that no longer resolve are treated as deleted. `.deleted` ids are removed with `deleteAppEntities(identifiedBy:ofType:)`.
- The set of ids currently in the index is kept in a JSON file at `stateURL` (`Application Support/SpotlightIndexedIDs.json`), with new ids added before they are indexed and removed only after a successful delete. A crash in between then leaves an id too many, which the next full pass cleans up, never an entry nobody knows about.
- `runFullPass()`: if the state file is missing or unreadable, `deleteAppEntities(ofType: ReceiptEntity.self)` first. Then index every receipt in batches of 100 at low task priority, each batch re-read with `records(for:)` in its own job, and delete entries for ids in the state file that `allReceiptIDs()` no longer contains.
- `AppModel.appBecameActive()` calls `start()` once, runs a full pass 3 seconds after the first activation, and again on the first activation of each later calendar day.
- Every Core Spotlight error is logged (`Logger`, category "Spotlight") and otherwise ignored.

- [ ] **Step 1:** Write `SpotlightIndexer` as above.
- [ ] **Step 2:** Wire it into `AppModel` (an optional `spotlight` property, nil unless `indexesSpotlight`) and `appBecameActive()`.
- [ ] **Step 3:** Run both `xcodebuild` verification commands and `swift test --package-path Packages/ReceiptKit`. Expected: success, no new warnings.
- [ ] **Step 4 (Simulator):** With the app installed and holding sample receipts, search Spotlight for a store name: the receipt appears with its title and subtitle. Tap it: the app opens on that receipt. Rename the store in the app, then search the new name (found) and the old name (not found). Delete the receipt and search again (not found). Then relaunch and delete a receipt about 3 seconds in, as the full pass runs: it stays gone from Spotlight.
  - If tapping a result does not run `OpenReceiptIntent`, handle the tap instead with `.onContinueUserActivity(CSSearchableItemActionType)` on the root view, mapping the item back to the receipt id, and note which path is used in the commit message.
- [ ] **Step 5:** Commit: "Spotlight: index receipts and keep the index current".

### Task 7: Catalogs, final checks, hand-over list

**Files:**
- Modify: `ReceiptSaver/Localizable.xcstrings`, `ReceiptSaver/AppShortcuts.xcstrings`, `ReceiptSaver/InfoPlist.xcstrings`, `ReceiptSaverControls/Localizable.xcstrings` (only as the sync requires)

- [ ] **Step 1:** Sync every catalog from both platforms' build output. Expected: 0 stale keys, 0 "needs review".
- [ ] **Step 2:** Run all three verification commands. Expected: all tests pass; both builds succeed with no source warnings.
- [ ] **Step 3:** Confirm the privacy manifest needs no change (no new required-reason API beyond `UserDefaults`, already declared). If the indexer's state file uses file timestamps, declare `C617.1`.
- [ ] **Step 4:** Commit: "Phase 2: catalogs and final checks".
- [ ] **Step 5:** Report the checks only the user can do on real devices:
  - Install the finished build on the iPhone. (Signing and the Control Center button were checked in Task 1 Step 8; a quick tap confirms they still work.)
  - The same control on the Lock Screen and the Action button.
  - Find Receipt by voice, with and without saying a store, and answering "the Target receipt"; one match opens the receipt, several show the filtered list, none shows the empty list.
  - Open Receipt in Shortcuts shows recent receipts and searches.
  - Spotlight on the phone and the Mac: a store name, a word printed on a receipt, a tag; tapping opens the receipt, including from a cold start.
  - Import an archive, then find an imported receipt in Spotlight.
