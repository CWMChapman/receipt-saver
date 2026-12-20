# Receipt Saver — Phase 1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build phase 1 ("Core") of Receipt Saver. It's a native SwiftUI app for iPhone, iPad and Mac with these features:
- Capture receipts; typing is never required
- Read and extract store, date, total and address on-device
- Search everything, including item names
- Tags
- Barcode display for the cashier
- Store map preview
- Return-by dates, reminders, and per-store return windows
- Export/Import
- A "Scan Receipt" Shortcut
- The app icon

**Architecture:** All logic lives in a local Swift package, `ReceiptKit`, which is unit-tested with `swift test` on macOS. A thin multiplatform SwiftUI app target holds the views, App Intents and platform adapters. SwiftData is local-only, but the models follow the CloudKit rules in the spec. Every write goes through the `ReceiptStore` model actor. Images are files on disk, never database blobs.

**Tech Stack:** Swift 6 (language mode 6), SwiftUI, SwiftData, Vision, VisionKit, Foundation Models, Core Image, MapKit, UserNotifications, App Intents, Swift Testing. No third-party dependencies.

**Spec:** `docs/superpowers/specs/2026-12-20-receipt-saver-design.md`

## Global Constraints

- **Deployment targets:** iOS 27.0, iPadOS 27.0, macOS 27.0. Swift language mode 6, strict concurrency.
- **One multiplatform app target** (native Mac, not "Designed for iPad"). The layout adapts to any window size via `NavigationSplitView`.
- **No third-party dependencies**, in the app or the package.
- **CloudKit-ready model rules:**
  - Every model has `id: UUID`, `createdAt` and `modifiedAt`.
  - No `@Attribute(.unique)`.
  - Every attribute is optional or has a default.
  - Every relationship is optional with an inverse.
  - Every record has `collectionID`; `"personal"` is the only value used in phase 1, and `"family"` is reserved.
- **Images:** stored at `Application Support/Receipts/<receipt-id>/page-<n>.heic`, plus `thumbnail.heic`. The model stores file names only.
- **Writes:** views never write SwiftData or image files directly. All writes go through `ReceiptStore`. Reads via `@Query` are fine.
- **Typing is never required.** A scan is saved the moment the scanner finishes, and processing happens afterwards.
- **User edits win:** an extracted value never overwrites a field listed in `userEditedFields`.
- **Starter tags:** `HSA`, `Warranty`, `Tax`. A tag is its name, so tags match by name across collections.
- **Reminders:**
  - Defaults: 3 days before the return-by date, and on the morning of it. "Morning" means 09:00 local time.
  - The lead time can be changed in Settings.
  - No reminder is scheduled for a time already in the past.
- **Store policies:**
  - A policy from either collection applies to receipts in both. If both collections have one, the newest `modifiedAt` wins.
  - Return-by = purchase date + window days.
- **Map location** comes from the address printed on the receipt, never from the phone's location.
- **All user-facing text** lives in a String Catalog (`Localizable.xcstrings`). Every control has an accessibility label, and the app supports Dynamic Type.
- **Currency:** US receipts and USD first. `currencyCode` is still stored per receipt.

## Review Focus

1. **A blank or unreadable scan** (no text found) is still saved, with `needsReview = true`. It has no extracted fields, shows in the list under its capture date, and nothing crashes. *(Task 9 test `blankScanStillSaved`.)*
2. **An old receipt scanned after its return window has closed** gets its return-by date, but no reminders and no "Return soon" entry. *(Task 5 test `expiredWindowNotReturnSoon`, Task 11 test `pastDatesNotScheduled`.)*
3. **A receipt deleted while its processing is still running** must not come back and must leave no orphaned files. *(Task 9 test `deletedDuringProcessingStaysDeleted`.)*
4. **Store name variants** such as "TARGET #1234", "Target Store T-1234" and "target" share one return policy. *(Task 5 test `variantsNormalizeTogether`.)*
5. **Importing an archive that overlaps local data:** receipts are matched by id, and the newer `modifiedAt` wins. Importing the same archive twice creates no duplicates. *(Task 12 tests `importTwiceNoDuplicates`, `newerLocalEditKept`.)*

---

## File Structure

```
receipt-saver/
├── ReceiptSaver.xcodeproj                 (created in Xcode by the user, Task 1)
├── ReceiptSaver/                          app target (multiplatform)
│   ├── ReceiptSaverApp.swift              @main, ModelContainer, environment wiring
│   ├── AppModel.swift                     @Observable: store, processor, scanner routing
│   ├── Views/
│   │   ├── RootSplitView.swift            NavigationSplitView: sidebar / list / detail
│   │   ├── SidebarView.swift              collections + tags + "Return soon"
│   │   ├── ReceiptListView.swift          search, sections, rows
│   │   ├── ReceiptRow.swift
│   │   ├── ReceiptDetailView.swift
│   │   ├── ReceiptEditView.swift
│   │   ├── BarcodeFullScreenView.swift
│   │   ├── StoreMapPreview.swift
│   │   └── SettingsView.swift
│   ├── Capture/
│   │   ├── DocumentScannerView.swift      iOS/iPadOS VisionKit wrapper
│   │   └── ImportHandling.swift           file importer, drop, Continuity Camera (all platforms)
│   ├── Platform/
│   │   └── ScreenBrightness.swift         protocol + iOS impl + macOS no-op
│   ├── Intents/
│   │   ├── ScanReceiptIntent.swift
│   │   └── ReceiptShortcuts.swift         AppShortcutsProvider
│   ├── Localizable.xcstrings
│   ├── PrivacyInfo.xcprivacy
│   └── AppIcon.icon                       (Icon Composer, Task 18)
├── Design/AppIcon/                        SVG layers for the icon
└── Packages/ReceiptKit/
    ├── Package.swift
    ├── Sources/ReceiptCore/
    │   ├── Schema/SchemaV1.swift          VersionedSchema, Receipt, MerchantPolicy
    │   ├── Schema/MigrationPlan.swift
    │   ├── Values.swift                   CollectionID, ReturnStatus, DetectedBarcode, ReceiptField
    │   ├── ImageStore.swift
    │   ├── ReceiptStore.swift             @ModelActor
    │   ├── ReceiptSearch.swift
    │   ├── ReturnWindow.swift             MerchantNameNormalizer, return-by math, Return soon rule
    │   ├── TagLibrary.swift
    │   └── Records.swift                  Codable DTOs (archive now, sync later)
    ├── Sources/ReceiptProcessing/
    │   ├── TextRecognizer.swift
    │   ├── FieldExtraction.swift          ExtractedFields, FieldExtractor protocol
    │   ├── HeuristicExtractor.swift
    │   ├── ModelExtractor.swift           Foundation Models
    │   ├── Barcodes.swift                 detect, rank, render
    │   ├── AddressGeocoder.swift
    │   ├── MapSnapshotCache.swift
    │   └── ReceiptProcessor.swift         pipeline orchestrator
    ├── Sources/ReceiptReminders/ReminderScheduler.swift
    ├── Sources/ReceiptArchive/ArchiveService.swift
    └── Tests/                             one test target per module, mirroring Sources
```

---

### Task 1: Toolchain, repository and project skeleton

**Files:**
- Create: `.gitignore`, `Packages/ReceiptKit/Package.swift`, one placeholder source file per module, and `Tests/ReceiptCoreTests/SmokeTests.swift`
- Create (user, in Xcode): `ReceiptSaver.xcodeproj`, `ReceiptSaver/`

**Interfaces:**
- Produces:
  - SwiftPM library products `ReceiptCore`, `ReceiptProcessing`, `ReceiptReminders`, `ReceiptArchive`.
  - Dependency order: Core ← Processing, Core ← Reminders, Core ← Archive.
  - Platforms `.iOS("27.0")`, `.macOS("27.0")`.
  - Swift tools version 6.2 or later.

- [ ] **Step 1: The user installs Xcode.** This machine currently has only Command Line Tools. Install the current Xcode, with the iOS 27 and macOS 27 SDKs, from the App Store, then run `sudo xcode-select -s /Applications/Xcode.app` and `xcodebuild -runFirstLaunch`.
  - Verify: `xcodebuild -version` prints an Xcode version that supports iOS 27.
- [ ] **Step 2:** In the project root, run `git init`, add a `.gitignore` (Xcode user data, `.build/`, `DerivedData/`, `.DS_Store`), and commit the existing `docs/`.
- [ ] **Step 3: The user creates the app in Xcode.** Settings:
  - File ▸ New ▸ Project ▸ Multiplatform ▸ App
  - Product Name `ReceiptSaver`; the bundle ID uses their own reverse-DNS prefix
  - Storage None (the store is wired up in Task 13)
  - Testing System Swift Testing
  - Saved into the project root
  - Deployment targets set to iOS 27.0 and macOS 27.0
  - Swift Language Version 6
  - Signing: their Personal Team
- [ ] **Step 4:** Create `Packages/ReceiptKit` with the four modules and test targets. Add the package to the app target in Xcode as a local package (the user can do this, or the agent can by editing the project through Xcode). Link all four libraries.
- [ ] **Step 5:** Write `SmokeTests.swift` with `@Test func packageBuilds() { #expect(true) }`.
  - Run: `swift test --package-path Packages/ReceiptKit`. Expected: 1 test passed.
- [ ] **Step 6:** Verify that the app builds for both platforms:
  - `xcodebuild -scheme ReceiptSaver -destination 'generic/platform=iOS Simulator' build`. Expected: `** BUILD SUCCEEDED **`.
  - `xcodebuild -scheme ReceiptSaver -destination 'platform=macOS' build`. Expected: `** BUILD SUCCEEDED **`.
- [ ] **Step 7:** Commit with the message "Project skeleton: multiplatform app + ReceiptKit package".

### Task 2: Data model v1

**Files:**
- Create: `Sources/ReceiptCore/Values.swift`, `Schema/SchemaV1.swift`, `Schema/MigrationPlan.swift`
- Test: `Tests/ReceiptCoreTests/ModelTests.swift`

**Interfaces:**
- Produces:
  - `enum CollectionID: String, Codable, Sendable { case personal, family }`
  - `enum ReturnStatus: String, Codable, Sendable { case none, open, returned, kept }`
  - `enum ReceiptField: String, Codable, Sendable, CaseIterable { case merchantName, merchantAddress, purchaseDate, total, currencyCode, returnByDate, location }`
  - `struct DetectedBarcode: Codable, Hashable, Sendable { var symbology: String; var payload: String; var pageIndex: Int; var boundingBox: CGRect /* normalized 0–1 */ }`
  - `enum SchemaV1: VersionedSchema` (version 1.0.0), with these models:
    - `@Model final class Receipt`, with every field listed in the spec's "Models (v1)". Storage notes:
      - `collectionID` and `returnStatus` are stored as raw `String`s, with computed typed accessors.
      - `userEditedFields: [String]`.
      - `tagNames: [String] = []`.
      - `barcodes: [DetectedBarcode] = []`.
      - `pageFileNames: [String] = []`.
      - `total: Decimal?`.
      - `currencyCode: String = "USD"`.
      - `recognizedText: String = ""`.
      - `needsReview: Bool = true`.
    - `@Model final class MerchantPolicy { id, collectionID, createdAt, modifiedAt, normalizedMerchantName: String = "", returnWindowDays: Int = 0 }`
  - `typealias Receipt = SchemaV1.Receipt`, `typealias MerchantPolicy = SchemaV1.MerchantPolicy`
  - `enum ReceiptMigrationPlan: SchemaMigrationPlan` (schemas: `[SchemaV1.self]`, stages: `[]`)
  - `func makeModelContainer(inMemory: Bool) throws -> ModelContainer`, with `cloudKitDatabase: .none`

- [ ] **Step 1: Write the failing tests.**
  - `newReceiptDefaults`: a new `Receipt()` has `collection == .personal`, `returnStatus == .none`, `needsReview == true`, `tagNames == []`, `currencyCode == "USD"`, and `createdAt == modifiedAt`.
  - `roundTripsThroughContainer`: insert a receipt with 2 barcodes, `total = Decimal(string: "42.18")`, and tags `["HSA"]` into an in-memory container. Fetch it, and the values are equal.
- [ ] **Step 2:** Run `swift test --package-path Packages/ReceiptKit --filter ModelTests`. Expected: FAIL to compile (types missing).
- [ ] **Step 3:** Implement the code in `Values.swift`, `SchemaV1.swift` and `MigrationPlan.swift`.
- [ ] **Step 4:** Run the same command. Expected: PASS.
- [ ] **Step 5:** Commit with the message "Data model v1 (CloudKit-ready)".

### Task 3: ImageStore

**Files:**
- Create: `Sources/ReceiptCore/ImageStore.swift`
- Test: `Tests/ReceiptCoreTests/ImageStoreTests.swift`

**Interfaces:**
- Produces: `struct ImageStore: Sendable`, with:
  - `init(root: URL)` and `static func appDefault() throws -> ImageStore`. The default root is `Application Support/Receipts`.
  - `func savePages(_ pages: [CGImage], for id: UUID) throws -> [String]`. It writes `page-0.heic` … and `thumbnail.heic` (longest side 400 px), then returns the page file names.
  - `func url(for fileName: String, receipt id: UUID) -> URL`
  - `func thumbnailURL(for id: UUID) -> URL`
  - `func deleteAll(for id: UUID) throws`
  - `func folder(for id: UUID) -> URL`

- [ ] **Step 1: Write the failing tests.** All use a temp-directory root.
  - `savesPagesAndThumbnail`: saving 3 generated 100×300 images returns `["page-0.heic","page-1.heic","page-2.heic"]`, and all 4 files exist.
  - `deleteRemovesFolder`: after `deleteAll`, the folder no longer exists.
  - `manyPages`: 25 pages, all saved. Then delete, and the folder is gone. *(Review Focus: long receipts.)*
- [ ] **Step 2:** Run with `--filter ImageStoreTests`. Expected: FAIL.
- [ ] **Step 3:** Implement with `CGImageDestination` using HEIC (`UTType.heic`), at compression quality 0.8.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit with the message "ImageStore".

### Task 4: Search

**Files:**
- Create: `Sources/ReceiptCore/ReceiptSearch.swift`
- Test: `Tests/ReceiptCoreTests/ReceiptSearchTests.swift`

**Interfaces:**
- Produces:
  - `struct ReceiptFilter: Sendable, Equatable { var text: String = ""; var collection: CollectionID? = nil; var tag: String? = nil; var returnableOnly: Bool = false }`
  - `enum ReceiptSearch { static func matches(_ r: Receipt, filter: ReceiptFilter, now: Date) -> Bool }`
  - The search is in memory over `@Query` results. That's deliberate: a household's receipts number in the thousands at most.

- [ ] **Step 1: Write the failing tests.**
  - `matchesMerchantCaseInsensitive`: "target" matches a receipt whose merchant is "Target".
  - `matchesItemInRecognizedText`: "dewalt" matches when the text contains "DEWALT DRL 20V".
  - `matchesTagAndNotes`.
  - `amountWholeDollar`: "42" matches a $42.18 receipt, and "$42.18" and "42.18" match it too. "421" doesn't.
  - `multipleWordsAllMustMatch`: "target hsa" matches only a Target receipt that also has the HSA tag.
  - `filtersCollectionTagReturnable`: `returnableOnly` keeps only receipts with `returnStatus == .open` and `returnByDate >= start of today`.
- [ ] **Step 2:** Run with `--filter ReceiptSearchTests`. Expected: FAIL.
- [ ] **Step 3:** Implement. Split the text into whitespace tokens. Each token must match at least one of: merchant, recognizedText, notes, tagNames (all with `localizedStandardContains`), or the amount rule. The amount rule: strip `$` and `,`, then either the token parses as a Decimal equal to the total, or the token is all digits and equals the total's whole-dollar part.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit with the message "Receipt search".

### Task 5: Return windows

**Files:**
- Create: `Sources/ReceiptCore/ReturnWindow.swift`
- Test: `Tests/ReceiptCoreTests/ReturnWindowTests.swift`

**Interfaces:**
- Produces:
  - `enum MerchantNameNormalizer { static func normalize(_ name: String) -> String }`
  - `enum ReturnWindow`, with:
    - `static func returnBy(purchase: Date, windowDays: Int, calendar: Calendar) -> Date`. The result is the end of that day.
    - `static func bestPolicy(for merchant: String, in policies: [MerchantPolicy]) -> MerchantPolicy?`. It matches on the normalized name, ignores collection, and the newest `modifiedAt` wins.
    - `static func isReturnSoon(_ r: Receipt, now: Date) -> Bool`. True when the status is `.open` and the return-by date is on or after the start of today.

- [ ] **Step 1: Write the failing tests.**
  - `variantsNormalizeTogether`: "TARGET #1234", "Target Store T-1234", " target " and "Target." all normalize to "target". "Home Depot #0421" normalizes to "home depot". The rule: lowercase; drop store-number tokens (`#\d+`, `T-\d+`, standalone `\d{3,}`) and the words "store" and "inc"; strip punctuation; collapse whitespace.
  - `returnByAddsDays`: Dec 18 2026 + 90 days → Mar 18 2027, 23:59:59, in the test calendar's time zone.
  - `newestPolicyWinsAcrossCollections`: a personal policy (Target, 30, older) and a family policy (Target, 90, newer) → 90.
  - `expiredWindowNotReturnSoon`: purchased 120 days ago with a 90-day window → `isReturnSoon == false`. *(Review Focus 2.)*
- [ ] **Step 2:** Run with `--filter ReturnWindowTests`. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit with the message "Return window rules".

### Task 6: ReceiptStore and TagLibrary

**Files:**
- Create: `Sources/ReceiptCore/ReceiptStore.swift`, `TagLibrary.swift`
- Test: `Tests/ReceiptCoreTests/ReceiptStoreTests.swift`, `TagLibraryTests.swift`

**Interfaces:**
- Consumes: Tasks 2, 3 and 5.
- Produces:
  - `struct FieldEdits: Sendable`. It has optional fields matching `ReceiptField`, using a double-optional for "set to nil".
  - `@ModelActor actor ReceiptStore`, initialized with `init(modelContainer:imageStore:)`. Methods:
    - `func createReceipt(pages: [CGImage], collection: CollectionID) async throws -> UUID`. It saves the images first, then inserts the receipt with `needsReview = true`.
    - `func applyUserEdits(_ edits: FieldEdits, to id: UUID) async throws`. It sets the fields, adds them to `userEditedFields`, and bumps `modifiedAt`. If `purchaseDate` changes and the return-by date wasn't user-edited, it recomputes it from the best policy.
    - `func applyExtracted(_ fields: ExtractedFieldValues, to id: UUID) async throws -> Bool`. It skips fields in `userEditedFields`, and returns false if the receipt no longer exists. When the receipt then has a purchase date and a merchant, and `returnByDate` isn't user-edited, it also applies `ReturnWindow.bestPolicy` (setting return-by and `returnStatus = .open`). `ExtractedFieldValues` is a plain Core struct: merchantName, merchantAddress, purchaseDate, total, currencyCode, recognizedText, barcodes, latitude, longitude, all optional.
    - `func setTags(_ names: [String], on id: UUID) async throws`
    - `func setReturnStatus(_ s: ReturnStatus, on id: UUID) async throws`
    - `func setReturnWindow(days: Int, forMerchantOf id: UUID) async throws`. It upserts a `MerchantPolicy` in the receipt's collection, then recomputes return-by for **every open receipt from that store whose return-by isn't user-edited**.
    - `func setPreferredBarcode(index: Int?, on id: UUID) async throws`
    - `func move(_ id: UUID, to: CollectionID) async throws`
    - `func delete(_ id: UUID) async throws`. It deletes the model and its image folder.
    - `func markReviewed(_ id: UUID) async throws`
    - `func snapshot(_ id: UUID) async throws -> ReceiptRecord?` (`ReceiptRecord` comes from Task 12; until then, Task 6 defines it in `Records.swift` with every Receipt field.)
  - `final class TagLibrary` (`@Observable`, `@MainActor`), backed by `UserDefaults` JSON. It provides `tags: [TagPreference]`, `add(_:)`, `remove(_:)` and `rename(_:to:)`. `TagPreference` is `{ name: String; colorName: String }`, and the starter tags are HSA, Warranty and Tax.

- [ ] **Step 1: Write the failing tests.** Use an in-memory container and a temp ImageStore.
  - `createSavesImagesThenModel`: after create, the record exists, `pageFileNames.count == pages.count`, and the files exist.
  - `userEditBlocksExtraction`: set the merchant via `applyUserEdits` to "Costco", then `applyExtracted` merchant "COSTCO WHOLESALE". The merchant stays "Costco".
  - `extractionAppliesToUneditedFields`.
  - `settingWindowAppliesToOtherOpenReceipts`: two Target receipts; set 90 days on one. Both get return-by dates.
  - `deleteRemovesFilesAndModel`.
  - `applyExtractedOnDeletedReturnsFalse`.
  - `tagLibraryStartsWithStarterTags`, and `renameTagPersists` (using its own `UserDefaults(suiteName:)`).
- [ ] **Step 2:** Run with `--filter "ReceiptStoreTests|TagLibraryTests"`. Expected: FAIL.
- [ ] **Step 3:** Implement. Every mutating method sets `modifiedAt = .now` and saves the context.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit with the message "ReceiptStore and TagLibrary".

### Task 7: Text recognition and heuristic extraction

**Files:**
- Create: `Sources/ReceiptProcessing/TextRecognizer.swift`, `FieldExtraction.swift`, `HeuristicExtractor.swift`
- Test: `Tests/ReceiptProcessingTests/HeuristicExtractorTests.swift`, `TextRecognizerTests.swift`

**Interfaces:**
- Produces:
  - `struct TextRecognizer: Sendable { func recognize(_ pages: [CGImage]) async throws -> String }`. It uses Vision's `RecognizeTextRequest` at the `.accurate` level with language correction, and returns lines top to bottom, with pages joined by `"\n"`.
  - `protocol FieldExtractor: Sendable { func extract(from text: String) async throws -> ExtractedFieldValues }`
  - `struct HeuristicExtractor: FieldExtractor`

- [ ] **Step 1: Write the failing tests.**
  - `heuristicFindsTotal`: in a fixture with "SUBTOTAL 39.00 / TAX 3.18 / TOTAL 42.18", the total is 42.18. A line with "TOTAL SAVINGS 5.00" is ignored.
  - `heuristicFindsDate`: "12/18/2026 14:32" → Dec 18 2026.
  - `heuristicMerchantIsFirstMeaningfulLine`: the first non-empty line with letters that isn't a date, phone number or address.
  - `heuristicAddressViaDataDetector`.
  - `recognizesRenderedText`: render "TOTAL 42.18" into a CGImage with Core Text, and `recognize` contains "42.18".
  - Fixture texts go in `Tests/ReceiptProcessingTests/Fixtures/*.txt`: Target, Costco, CVS and Home Depot-style layouts.
- [ ] **Step 2:** Run with `--filter "HeuristicExtractorTests|TextRecognizerTests"`. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit with the message "Text recognition + heuristic extraction".

### Task 8: On-device model extraction

**Files:**
- Create: `Sources/ReceiptProcessing/ModelExtractor.swift`
- Test: `Tests/ReceiptProcessingTests/ExtractionChainTests.swift`

**Interfaces:**
- Produces:
  - `@Generable struct ReceiptFieldsGuess`. It has merchantName, purchaseDateISO (`"yyyy-MM-dd"`), totalAmount (String), currencyCode and storeAddress, each with a `@Guide` description.
  - `struct ModelExtractor: FieldExtractor`. It uses `SystemLanguageModel.default`. If availability isn't `.available`, it throws `ModelExtractor.Unavailable`.
  - `struct ChainedExtractor: FieldExtractor { init(primary: FieldExtractor, fallback: FieldExtractor) }`. It uses the primary, falls back on a throw, and fills in any nil fields from the fallback.

- [ ] **Step 1: Write the failing tests** (with fake extractors).
  - `chainUsesFallbackWhenPrimaryThrows`.
  - `chainFillsMissingFieldsFromFallback`.
  - `modelGuessParsing`: a pure function `ExtractedFieldValues(guess:)` parses the ISO date and decimal string, and invalid strings become nil.
- [ ] **Step 2:** Run with `--filter ExtractionChainTests`. Expected: FAIL.
- [ ] **Step 3:** Implement. The session instructions say: "Extract fields from receipt text. Return nil for anything not present." Truncate the input to the first 6,000 characters.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5 (manual, on an iPhone 15 Pro or newer):** Scan 3 real receipts after Task 14 lands, and note the fields extracted. This step is recorded, not automated.
- [ ] **Step 6:** Commit with the message "Foundation Models extraction with heuristic fallback".

### Task 9: Barcodes and the processing pipeline

**Files:**
- Create: `Sources/ReceiptProcessing/Barcodes.swift`, `ReceiptProcessor.swift`
- Test: `Tests/ReceiptProcessingTests/BarcodeTests.swift`, `ReceiptProcessorTests.swift`

**Interfaces:**
- Consumes: Tasks 6, 7 and 8. `AddressGeocoding` from Task 10; until then, use a protocol stub declared here.
- Produces:
  - `enum Barcodes`, with:
    - `static func detect(in pages: [CGImage]) async throws -> [DetectedBarcode]`, using Vision's `DetectBarcodesRequest`.
    - `static func preferredIndex(_ codes: [DetectedBarcode]) -> Int?`
    - `static func render(_ code: DetectedBarcode, scale: CGFloat) -> CGImage?`. It uses Core Image generators for Code 128, QR, PDF417 and Aztec, and returns nil for anything else. The UI then shows the cropped region from the page image.
  - `actor ReceiptProcessor`, with `init(store: ReceiptStore, images: ImageStore, recognizer: TextRecognizer, extractor: FieldExtractor, geocoder: AddressGeocoding)` and `func process(_ id: UUID) async`.
  - The pipeline runs in this order: load pages → recognize → extract → detect barcodes → geocode the address → `applyExtracted`, which also applies the store policy. Errors are caught per stage. The receipt always stays saved.

- [ ] **Step 1: Write the failing tests.**
  - `detectsGeneratedCode128`: generate a Code 128 "123456789012" with CIFilter, detect it, and the payload matches.
  - `rankingPrefersLinearLongNumeric`: given [QR url, Code128 "1234", ITF "98765432101234"], index 2 is preferred.
  - `rendersSupportedSymbologies`: render isn't nil for Code 128, QR, PDF417 and Aztec, and is nil for EAN-13.
  - `blankScanStillSaved`: a plain white page → the receipt still exists, `recognizedText == ""`, and `needsReview == true`. *(Review Focus 1.)*
  - `deletedDuringProcessingStaysDeleted`: use a fake extractor that suspends until released. Delete the receipt, release the extractor, and afterwards there's no receipt and no folder. *(Review Focus 3.)*
  - `pipelineAppliesStorePolicy`: with an existing Target 90-day policy, processing a Target receipt sets return-by and `returnStatus == .open`.
- [ ] **Step 2:** Run with `--filter "BarcodeTests|ReceiptProcessorTests"`. Expected: FAIL.
- [ ] **Step 3:** Implement. For the deleted-receipt case, `applyExtracted` returning false ends the pipeline quietly, and the store's `delete` has already removed the files.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit with the message "Barcodes + processing pipeline".

### Task 10: Geocoding and map snapshots

**Files:**
- Create: `Sources/ReceiptProcessing/AddressGeocoder.swift`, `MapSnapshotCache.swift`
- Test: `Tests/ReceiptProcessingTests/MapSnapshotCacheTests.swift`

**Interfaces:**
- Produces:
  - `protocol AddressGeocoding: Sendable { func coordinate(for address: String) async throws -> CLLocationCoordinate2D? }`
  - `struct MapKitGeocoder: AddressGeocoding`, using `MKGeocodingRequest(addressString:)` and its first map item.
  - `actor MapSnapshotCache`, with `init(directory: URL)` and `func snapshot(for coordinate: CLLocationCoordinate2D, size: CGSize, scale: CGFloat, dark: Bool) async throws -> CGImage`. It uses `MKMapSnapshotter` with a 400 m span. Files are keyed by coordinate rounded to 5 decimals, plus size, scale and dark.

- [ ] **Step 1: Write the failing test.** `cacheKeyStable`: the same inputs give the same file name, and different dark modes give different names. (The snapshotter itself is verified manually in Task 15.)
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit with the message "Geocoding + map snapshot cache".

### Task 11: Reminders

**Files:**
- Create: `Sources/ReceiptReminders/ReminderScheduler.swift`
- Test: `Tests/ReceiptRemindersTests/ReminderSchedulerTests.swift`

**Interfaces:**
- Produces:
  - `protocol NotificationCenterProtocol: Sendable`, covering add, removePending(ids) and pendingIds. `UNUserNotificationCenter` conforms via an extension.
  - `struct ReminderScheduler`, with `init(center:, leadDays: Int = 3, hour: Int = 9, calendar: Calendar)`, plus:
    - `func reschedule(receiptID: UUID, merchant: String?, returnBy: Date?, status: ReturnStatus, now: Date) async`
    - `func cancel(receiptID: UUID) async`
  - Identifiers are `"return-\(id)-early"` and `"return-\(id)-dayof"`.
  - Notification copy (in the String Catalog):
    - Early: title "Return window closing", body "%@ return window closes in %d days." For a nil merchant, the body says "A receipt's return window…".
    - Day-of: title "Last day to return", body "Today is the last day to return your %@ purchase."
  - Each notification's userInfo holds `receiptID`, so tapping it opens the receipt.

- [ ] **Step 1: Write the failing tests** (with a fake center).
  - `schedulesEarlyAndDayOf`: return-by Mar 18 → requests at Mar 15 09:00 and Mar 18 09:00.
  - `pastDatesNotScheduled`: when now is Mar 16, only the day-of reminder is scheduled. When now is Mar 19, nothing is. *(Review Focus 2.)*
  - `nonOpenStatusCancels`: `.returned` removes both.
  - `rescheduleReplacesOld`.
- [ ] **Step 2:** Run with `--filter ReminderSchedulerTests`. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit with the message "Return reminders".

### Task 12: Export / Import archive

**Files:**
- Modify: `Sources/ReceiptCore/Records.swift`
- Create: `Sources/ReceiptArchive/ArchiveService.swift`
- Test: `Tests/ReceiptArchiveTests/ArchiveServiceTests.swift`

**Interfaces:**
- Consumes: `ReceiptStore`, `ImageStore`, `TagLibrary` data.
- Produces:
  - `struct ArchiveManifest: Codable { var formatVersion: Int = 1; var exportedAt: Date; var receipts: [ReceiptRecord]; var policies: [MerchantPolicyRecord]; var tags: [TagPreference] }`
  - `struct ArchiveService`, with:
    - `func export(to parent: URL, tags: [TagPreference]) async throws -> URL`. It creates the folder `ReceiptSaver Export yyyy-MM-dd HHmm/`, containing `receipts.json` (ISO 8601 dates, sorted keys), `images/<id>/<files>`, and `receipts.csv`.
    - `func importArchive(at folder: URL) async throws -> ImportSummary`, where `ImportSummary` is `{ added: Int, updated: Int, skipped: Int, tags: [TagPreference] }`. The caller merges `tags` into `TagLibrary` on the main actor.
  - CSV columns, in this exact order: `id,purchaseDate,merchant,total,currency,collection,tags,returnBy,returnStatus,notes`. Tags are joined with `;`, and the CSV uses RFC 4180 quoting.
  - Merge rule: match by `id`. A record is updated only if the incoming `modifiedAt` is newer. Policies merge the same way. Tags are merged into the union, by name.
  - An unknown `formatVersion` greater than 1 throws `ArchiveError.unsupportedVersion`.

- [ ] **Step 1: Write the failing tests.**
  - `roundTripLossless`: export 3 receipts (with barcodes, tags, edited fields and a policy) and import them into a fresh store. The `ReceiptRecord`s are equal and the image files are byte-equal.
  - `importTwiceNoDuplicates`: the second import gives `added == 0`. *(Review Focus 5.)*
  - `newerLocalEditKept`: edit the receipt locally after export, then import. The local value is kept and counted as skipped. *(Review Focus 5.)*
  - `csvQuotesCommasAndQuotes`: notes containing `he said "hi", ok` round-trip correctly.
  - `rejectsFutureVersion`.
- [ ] **Step 2:** Run with `--filter ArchiveServiceTests`. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit with the message "Lossless export/import".

### Task 13: App shell, list and search

**Files:**
- Create: `ReceiptSaverApp.swift`, `AppModel.swift`, `Views/RootSplitView.swift`, `SidebarView.swift`, `ReceiptListView.swift`, `ReceiptRow.swift`, `Localizable.xcstrings`

**Interfaces:**
- Consumes: Tasks 2–11.
- Produces:
  - `@MainActor @Observable final class AppModel`. It holds `store`, `processor`, `reminders`, `tags` and `filter: ReceiptFilter`. It also holds `selection: UUID?`, `isScannerPresented: Bool` and `pendingImport: Bool`, and has `func ingest(pages: [CGImage]) async`. `ingest` creates the receipt, selects it, starts `processor.process` in a detached Task, and then reschedules reminders.
  - `AppModel.shared` is created in the `App` initializer. App Intents use it too (Task 17).

- [ ] **Step 1:** `ReceiptSaverApp` builds the container with `makeModelContainer(inMemory: false)`, injects `.modelContainer` and `.environment(appModel)`, and opens `RootSplitView` in a `WindowGroup`.
- [ ] **Step 2:** Build `RootSplitView` as a `NavigationSplitView` (sidebar / content / detail).
  - The sidebar has All, Mine, Return soon, and the tags from `TagLibrary`. Family is hidden until it exists.
  - On compact widths it collapses to a stack automatically. Don't use a fixed frame anywhere.
- [ ] **Step 3:** Build `ReceiptListView`.
  - It reads `@Query(sort: \Receipt.createdAt, order: .reverse)` and applies `ReceiptSearch.matches`.
  - `.searchable` uses the prompt "Search store, item, amount".
  - Sections: "Return soon" (sorted by return-by, ascending), then month sections keyed on `purchaseDate ?? createdAt`.
  - Toolbar: a **+** button (`Label("Scan Receipt", systemImage: "doc.viewfinder")`) that sets `isScannerPresented`, and an Import button.
  - The empty state is a `ContentUnavailableView`.
- [ ] **Step 4:** Build `ReceiptRow`.
  - It shows the thumbnail, merchant (or "Receipt" when it's missing), the total formatted with `.currency(code:)`, and the date.
  - A return badge reads "Return in N days" / "Last day"; a "Review" dot appears when `needsReview`.
  - The whole row is one combined accessibility element with a full spoken summary.
- [ ] **Step 5:** Add iPad and Mac commands with a `CommandMenu("Receipt")`:
  - Scan Receipt `⌘N`, Import `⌘I`, Delete `⌘⌫` (with confirmation).
  - Find is `⌘F` (from `.searchable`).
  - Multiple windows come from `WindowGroup` with no extra work.
- [ ] **Step 6:** Verify:
  - Both `xcodebuild` builds from Task 1 Step 6 succeed.
  - In a SwiftUI preview with sample data (an in-memory container and 6 receipts), the sections render correctly.
  - Resize: run on the Mac, and in the iPad simulator in a resizable window. Drag from narrowest to widest; the layout switches between stack and split with no clipping.
- [ ] **Step 7:** Commit with the message "App shell, list, search".

### Task 14: Capture on every platform

**Files:**
- Create: `Capture/DocumentScannerView.swift`, `Capture/ImportHandling.swift`
- Modify: `RootSplitView.swift`, `ReceiptSaverApp.swift`, and Info settings (`NSCameraUsageDescription`: "Receipt Saver uses the camera to scan your receipts.")

**Interfaces:**
- Consumes: `AppModel.ingest(pages:)`.
- Produces:
  - `DocumentScannerView`, a `UIViewControllerRepresentable` around `VNDocumentCameraViewController`. It's `#if os(iOS)` only and reports `[CGImage]`.
  - `func pages(fromImportedURL: URL) throws -> [CGImage]`, which renders each PDF page at 2×, or loads an image file.

- [ ] **Step 1:** On iOS and iPadOS, `isScannerPresented` shows `DocumentScannerView` as a `.fullScreenCover`. Finishing calls `ingest`; cancelling just dismisses.
- [ ] **Step 2:** On all platforms:
  - `.fileImporter(allowedContentTypes: [.image, .pdf], allowsMultipleSelection: true)`. Each file becomes one receipt.
  - `.dropDestination(for: URL.self)` on the list.
- [ ] **Step 3:** On macOS, add `ImportFromDevicesCommands()` to `.commands`, and `.importsItemProviders([.image, .pdf])` on the root view, so "Import from iPhone ▸ Scan Documents" creates a receipt.
- [ ] **Step 4: Manual verification.**
  - On an iPhone: scan a receipt, and it appears in the list immediately with a Review dot. Within seconds, the store and total fill in.
  - On the Mac: Continuity Camera scan, Files import and drag-and-drop each create a receipt.
- [ ] **Step 5:** Commit with the message "Capture: camera, import, Continuity Camera, drop".

### Task 15: Receipt detail and editing

**Files:**
- Create: `Views/ReceiptDetailView.swift`, `ReceiptEditView.swift`, `BarcodeFullScreenView.swift`, `StoreMapPreview.swift`, `Platform/ScreenBrightness.swift`

**Interfaces:**
- Consumes: the `ReceiptStore` methods (Task 6), `Barcodes.render` (Task 9), `MapSnapshotCache` (Task 10), `ReminderScheduler` (Task 11).
- Produces: `protocol ScreenBrightnessControlling { func boostToMax(); func restore() }`. The iOS implementation uses the window scene's screen; on macOS it does nothing.

- [ ] **Step 1:** Detail layout, matching the spec sketch:
  - Page images are zoomable and pageable.
  - The merchant, total, date and collection follow.
  - A return section shows "Return by …" with Returned / Kept buttons and "Set return window…". Setting a window asks for days and calls `setReturnWindow`.
  - "Show barcode" appears only when there are barcodes.
  - Then the map preview, tag chips with an add button, and notes.
  - The ⋯ menu has Share (a `ShareLink` of the page images, or a PDF made from them), Move to collection (hidden until Family exists), and Delete with a confirmation dialog.
- [ ] **Step 2:** Edit sheet. It's a form with merchant, date, total, address and return-by. Saving calls `applyUserEdits`, then reschedules reminders. Opening the detail of a `needsReview` receipt shows a small "Check details" banner. Confirming it calls `markReviewed`.
- [ ] **Step 3:** `BarcodeFullScreenView`.
  - A white background with the rendered barcode at maximum width, and the payload text below it.
  - With several barcodes, a paged `TabView` starts on the preferred one. "Use this one" calls `setPreferredBarcode`.
  - Brightness is boosted on appear and restored on disappear, including when the app goes to the background.
  - If `render` returns nil, show the cropped region of the page.
- [ ] **Step 4:** `StoreMapPreview`.
  - It's shown only when coordinates exist. It uses the cache snapshot, matched to the color scheme.
  - Tapping it opens Apple Maps via `MKMapItem.openInMaps`.
  - Accessibility label: "Map showing <merchant>".
- [ ] **Step 5: Manual verification on device.**
  - Edit the merchant, then trigger reprocessing (relaunch). The edit sticks.
  - Barcode: scan a real receipt with a barcode. The full-screen code can be scanned by a second phone's Camera or code scanner.
  - Map shows the right store.
  - Return reminders appear in Settings ▸ Notifications pending (test with a 0-day lead).
- [ ] **Step 6:** Commit with the message "Receipt detail, edit, barcode, map".

### Task 16: Settings

**Files:**
- Create: `Views/SettingsView.swift`
- Modify: `ReceiptSaverApp.swift`. Add a `Settings` scene on macOS; on iOS, Settings is a sheet from the sidebar toolbar.

**Interfaces:**
- Consumes: `TagLibrary`, `ArchiveService`, and `ReminderScheduler` (lead days are persisted in `@AppStorage("reminderLeadDays")`, default 3).

- [ ] **Step 1:** Sections:
  - **Default collection:** a picker showing only Mine for now.
  - **Reminders:** a lead-days stepper (0–14). Changing it reschedules every open receipt.
  - **Tags:** add, rename and delete. Renaming updates `tagNames` on every receipt through the store, using a new `func renameTag(_ old: String, to new: String) async throws` on `ReceiptStore`, with a unit test `renameTagUpdatesReceipts` in `ReceiptStoreTests`.
  - **Data:** "Export All Receipts…" (a folder picker, then a progress indicator, then a share/reveal) and "Import Receipts…" (shows the `ImportSummary`).
- [ ] **Step 2:** Run `swift test --package-path Packages/ReceiptKit --filter renameTagUpdatesReceipts`. Expected: PASS after implementing.
- [ ] **Step 3:** Manually verify that export goes to iCloud Drive in Files, then delete the app, reinstall, and import. All receipts return.
- [ ] **Step 4:** Commit with the message "Settings: tags, reminders, export/import".

### Task 17: Scan Receipt intent and shortcut

**Files:**
- Create: `Intents/ScanReceiptIntent.swift`, `Intents/ReceiptShortcuts.swift`
- Modify: `ReceiptSaverApp.swift` (handle the notification tap → select the receipt)

**Interfaces:**
- Consumes: `AppModel.shared`.
- Produces:
  - `struct ScanReceiptIntent: AppIntent`: title "Scan Receipt", `static let openAppWhenRun = true` (or the current `supportedModes` foreground equivalent). `perform()` sets `AppModel.shared.isScannerPresented = true` on iOS, and `pendingImport = true` on macOS.
  - `struct ReceiptShortcuts: AppShortcutsProvider`, with phrases "Scan a receipt in \(.applicationName)", "Save a receipt in \(.applicationName)" and "Scan receipt with \(.applicationName)", and the system image `doc.viewfinder`.

- [ ] **Step 1:** Implement both.
- [ ] **Step 2:** Implement the notification tap. A `UNUserNotificationCenterDelegate` on `AppModel` reads `receiptID` and sets `selection`.
- [ ] **Step 3: Manual verification.**
  - "Scan Receipt" appears in the Shortcuts app with no setup.
  - It can be assigned to the Action button.
  - "Hey Siri, scan a receipt in Receipt Saver" opens the scanner.
  - Tapping a reminder opens that receipt.
- [ ] **Step 4:** Commit with the message "Scan Receipt App Intent + App Shortcuts".

### Task 18: Icon, accessibility and release polish

**Files:**
- Create: `Design/AppIcon/background.svg`, `barcode.svg`, `scanline.svg`, `ReceiptSaver/AppIcon.icon`, `ReceiptSaver/PrivacyInfo.xcprivacy`

- [ ] **Step 1:** Draw the three SVG layers on a 1024×1024 canvas:
  - A white/off-white background.
  - A black barcode of about 22 bars with varying widths, centered and taking up about 60% of the width.
  - A red (`#FF3B30`) horizontal scanner line across the full barcode width at the vertical center, about 3% of the height, with a soft glow.
- [ ] **Step 2 (user, in Icon Composer):**
  - Import the layers. Put the scan line on its own layer, so the Liquid Glass specular effect treats it separately.
  - Check the light, dark and tinted previews, then save as `AppIcon.icon` into `ReceiptSaver/`.
  - Set it as the app icon in the target's settings.
- [ ] **Step 3:** Privacy manifest: no tracking, no collected data. Declare required-reason APIs: UserDefaults (`CA92.1`) and file timestamps (`C617.1`) if `modifiedAt` uses file attributes; otherwise only UserDefaults.
- [ ] **Step 4: Accessibility pass.**
  - Run the Accessibility Inspector audit on the list, detail and settings views on iOS and macOS. Fix every warning.
  - Check the largest Dynamic Type size (AX5): no truncated controls, and rows wrap.
  - Check VoiceOver: a full path from scan to detail to barcode.
- [ ] **Step 5:**
  - Confirm `Localizable.xcstrings` has no stale or missing keys: build with "Use Compiler to Extract Swift Strings" enabled, and the catalog shows 0 "needs review".
  - Run `swift test --package-path Packages/ReceiptKit`. Expected: all tests pass.
  - Both `xcodebuild` builds succeed.
- [ ] **Step 6:** Commit with the message "App icon, privacy manifest, accessibility pass".

---

## Not in this plan (later phases per spec)

- **Phase 2:** Control Center control, Find Receipt intent, Spotlight indexing.
- **Phase 3:** import from Photos.
- **Phase 4:** widgets (App Groups).
- **Phase 5:** the CloudKit sync layer (CKSyncEngine) and Family sharing.
- **Phase 6:** item-by-item parsing, warranty reminders, tax/HSA export.
