# Receipt Saver — Design

Date: 2026-12-20
Status: Draft, awaiting approval

## Intent

Our house has piles of paper receipts, and finding "that one receipt" means digging through all of them. Receipt Saver is an Apple app (iPhone first, also iPad and Mac): snap a photo right after buying something, and the receipt is findable forever.

The main reason we look for a receipt is a **return**. Secondary uses are tagging receipts for things like **HSA** reimbursement, warranties and taxes.

Long term, each person has a **personal collection** synced to their own iCloud, and the household shares a **family collection**. Today the owner has a free Apple developer account, so CloudKit isn't available yet. The app must be built so that adding CloudKit later is *additive*, never a rewrite.

The app should feel like a gold-standard Apple app: first-party frameworks, current iOS design language, and every system integration Apple expects (Shortcuts, Siri, Control Center, Spotlight, accessibility).

## Goals

1. Capturing a receipt takes seconds, and typing is always optional.
2. Any receipt can be found by store, date, amount, tag, or any word printed on it, including item names.
3. The app knows when a return window closes and reminds you before it does.
4. At the store, the receipt's barcode can be shown so the employee can scan it.
5. Each receipt shows a map preview of the store, when the store's location is known.
6. The data model and storage are ready for CloudKit (private and family) from day one.

## Non-goals (for now)

- Budgeting, spending charts or expense analytics.
- Linking bank or credit-card accounts.
- Android or web apps.
- Structured item-by-item parsing with prices. Full-text search over the receipt covers finding items for now.
- Importing receipts from email.

## Anti-goals (failure even if it "works")

- **Required typing at capture.** If saving a receipt ever *requires* filling in a field, the app has failed its main purpose.
- **Losing receipts.** A receipt saved in the app must survive app updates, the 7-day free-signing expiry, and the future CloudKit migration.
- **Rework later.** No decision in phase 1 may force us to rewrite storage or migrate data in a lossy way when CloudKit arrives.
- **Non-Apple feel.** No third-party UI kits, no custom chrome fighting the system, no web views.

## Constraints

- **Free Apple developer account (personal team):**
  - Apps expire 7 days after install and must be reinstalled from Xcode. App data survives a reinstall over the top, but **deleting** the app deletes its data.
  - Not available: iCloud/CloudKit, App Groups, push notifications.
  - Available: local notifications, and App Intents that run in the app's own process.
  - At most 3 free-signed apps per device.
- **Platform (user's decision):** iOS 27 / iPadOS 27 / macOS 27 minimum, SwiftUI, Swift 6 language mode. **Primary devices:** iPhone 15 Pro or newer, so Apple Intelligence and the on-device Foundation Models framework are always available on the phone.
- **One multiplatform app (user's decision).** A single SwiftUI multiplatform target runs as a true native app on iPhone, iPad and Mac, not "Designed for iPad". The layout must adapt to any window size: iPhone, a resizable iPad window, side-by-side and multi-window use, foldable or other new form factors, and a freely resizable Mac window. Build it with `NavigationSplitView` (sidebar: collections and tags, then the list, then the detail), size classes and container-relative layout, so nothing assumes a fixed screen. Keyboard shortcuts, menu commands, multiple windows, and drag and drop of images and PDFs in and out are expected on iPad and Mac.
- **Capturing per platform:** iPhone and iPad use the VisionKit document camera. The Mac has no document camera, so it offers "Import from iPhone → Scan Documents" (Continuity Camera), Import from Files, and drag and drop of images and PDFs. All of these go through the same pipeline: text recognition, extraction, then save.
- **Platform-specific code** (camera, brightness control for the barcode screen, haptics) sits behind small platform adapters, so shared code stays free of `#if os` checks everywhere.
- **No third-party dependencies.** Everything uses Apple frameworks. This is my call.
- **Storage is SwiftData** (the user chose this approach; see Approaches).

## Approaches considered

| # | Approach | Trade-off |
|---|---|---|
| 1 | **SwiftData, local now. Later, a CloudKit sync layer built on CKSyncEngine for private and family zones.** | Modern, Apple-recommended storage and very little code now. Family sharing needs a hand-built sync layer later, because SwiftData has no built-in CKShare support as of late 2026. That layer is additive. |
| 2 | Core Data + NSPersistentCloudKitContainer | Private and shared sync are built in. But it's the older stack Apple is moving away from, needs more boilerplate, and is a worse fit for "gold standard" SwiftUI. |
| 3 | Files (image + JSON) in a user-picked iCloud Drive folder | Works with a free account, and the family could share a folder today. But everything would have to be migrated out once CloudKit exists, which is exactly the rework we're avoiding. |

**Chosen: Approach 1 (SwiftData).** It's Apple's modern stack and nothing is wasted. If Apple adds sharing to SwiftData, the custom sync layer can be dropped in favor of Apple's.

## What the user sees

### Home: the receipt list

```
┌──────────────────────────────────┐
│ Receipts                 [+] [⋯] │
│ 🔍 Search store, item, amount…   │
│ [All] [Mine] [Family] [HSA] [⚑]  │  ← filter chips: collection, tags, "returnable"
│ ── Return soon ───────────────── │
│ ▢ Target        $42.18  ⏳ 3 days │
│ ▢ Home Depot   $129.00  ⏳ 11 days│
│ ── December ──────────────────── │
│ ▢ Costco        $87.40   Dec 18  │
│ ▢ CVS  [HSA]    $23.99   Dec 15  │
└──────────────────────────────────┘
```

- The app opens to this list, not the camera.
- **Return soon** is pinned at the top. It holds receipts with an upcoming return-by date, sorted by soonest deadline.
- Below that, all receipts appear newest first, grouped by month.
- Search covers the store name, the full recognized text (so item names are searchable), notes, tag names, and amounts. For example, "42" matches $42.18.
- **+** opens the scanner.

### Capture

1. The VisionKit document camera opens, detects the receipt's edges, and straightens it. Multi-page receipts (long ones) are supported.
2. The receipt is saved **immediately** when the scan finishes. Nothing else is required.
3. Text recognition and field extraction run in the background. The receipt shows a subtle "Review" marker until the user looks at the extracted fields. Reviewing is optional and can be ignored forever.
4. The save goes to the default collection, set in Settings. Mine is the default until family sharing exists.

### Receipt detail

```
┌──────────────────────────────────┐
│ ‹ Back                  Edit  ⋯  │
│ [ receipt image, zoomable ]      │
│ Target                $42.18     │
│ Dec 18, 2026 · Mine              │
│ ⏳ Return by Mar 18  (90 days)    │
│ [▮▮▯▮▮▯▮ Show barcode ]           │
│ [ map preview of store ]         │
│ Tags: HSA  +                     │
│ Notes                            │
└──────────────────────────────────┘
```

- **Show barcode** opens a full-screen, high-contrast barcode at maximum screen brightness on iPhone and iPad, for the cashier to scan. Brightness is restored when the barcode is closed. On Mac, the barcode is simply shown large.
- **Map preview** is a static map snapshot. Tapping it opens Apple Maps.
- **Tags** can be added and removed freely. Built-in starter tags are HSA, Warranty and Tax, and users can create their own. A tag is just its name, so "HSA" is the same tag in Mine and in Family.
- The ⋯ menu offers: Share image or PDF, move to another collection, and Delete (with confirmation).

## How each feature works

### Text recognition and field extraction
- Text is read on-device with Vision's document/text recognition. The full text is stored as `recognizedText` and drives search.
- **Extraction:**
  - **Primary (where most of the effort goes):** the on-device Foundation Models framework, with a `@Generable` struct containing merchantName, purchaseDate, total, currency and storeAddress. Every target device supports it.
  - **Minimal fallback:** only for when the model is unavailable at that moment (Apple Intelligence turned off, or the model still downloading) or extraction fails: `NSDataDetector` for dates and addresses, plus a simple "amount next to TOTAL" rule. Keep the fallback small, and let the receipt stay marked "Review".
- Extracted values are suggestions. The user can edit any field, and edited fields are never overwritten by reprocessing.

### Barcode
- Vision barcode detection runs on each page. **Every** detected barcode is stored, with its symbology, payload, page and bounding box, because receipts often carry several (return/transaction code, survey QR, loyalty). This is my call.
- The app guesses which barcode is the transaction one: a linear code (Code 128, ITF, Code 39) beats a QR code, and longer numeric payloads win. The user can pick a different one in the barcode screen, and that choice is remembered.
- Display: the barcode is regenerated crisply with Core Image generators (Code 128, QR, PDF417, Aztec). For symbologies Core Image can't generate, the app shows a cropped, enhanced image of the barcode region instead.
- No barcode found → no "Show barcode" button.
- If there are several barcodes, the full-screen view lets you swipe between them.

### Map preview
- The location comes from the **store address printed on the receipt**, geocoded with MapKit. It does *not* use the phone's location at capture time, because receipts are often scanned later at home.
- If there's no address but there is a merchant name, the app may run an MKLocalSearch for that name and offer the top result as a suggestion. The suggestion is only shown after the user confirms it. This is my call; the builder may defer it.
- Coordinates are stored on the receipt, and the snapshot is rendered with `MKMapSnapshotter` and cached.

### Return windows and reminders
- Each receipt has an optional `returnByDate`.
- **Per-store memory:** when the user sets a return window for a store ("Target: 90 days"), the app saves a `MerchantPolicy`. Future receipts from that store automatically get return-by = purchase date + window. Stores are matched by a normalized store name. A policy saved in either collection applies to receipts in both. When both collections have one for the same store, the newest wins. (My call: a store's return policy is a fact about the store, not about who bought it.)
- **Reminders** are local notifications, 3 days before and on the morning of the return-by date. The default timing is my call, and it can be changed in Settings. Reminders are rescheduled whenever the date changes or the receipt is deleted.
- Users can mark a receipt "Returned" or "Kept", which clears its reminders and removes it from Return soon.

### System integration (Apple's way)
- **App Intents:** "Scan Receipt" (opens the app to the scanner) and "Find Receipt" (search). They're exposed through an `AppShortcutsProvider`, so they work in Shortcuts, from Siri ("Save a receipt in Receipt Saver"), and on the Action button.
- **Control Center:** a control (ControlWidget) that runs Scan Receipt. It only opens the app, so it needs no shared data container. The builder should verify this signs with a free account.
- **Spotlight:** receipts are indexed via App Intents `IndexedEntity` / Core Spotlight, so searching "Target receipt" on the home screen finds them.
- **Design:** standard SwiftUI navigation, lists and toolbars, so Liquid Glass comes from the system. Full Dynamic Type, VoiceOver labels on every control, a String Catalog for all text, and a privacy manifest.
- **App icon:** a barcode with a red horizontal scanner line across it. It's built in Icon Composer with layered light, dark and tinted variants.

## Data and storage (CloudKit-ready rules)

SwiftData is local-only in phase 1, but the model follows CloudKit rules from day one so sync can be added without a schema rewrite:

- Every model has `id: UUID`, plus `createdAt` and `modifiedAt` (used for sync conflict handling later).
- **No `@Attribute(.unique)`.** Every attribute is optional or has a default. Every relationship is optional and has an inverse.
- **Every receipt and store policy belongs to a collection**, stored as `collectionID: String` ("personal" for now). This later maps 1:1 to a CloudKit record zone: private zone for Mine, shared zone for Family. Moving a receipt between collections changes this one field.
- **Images are files, not database blobs.** Each page lives at `Application Support/Receipts/<receipt-id>/page-<n>.heic`, alongside a thumbnail. The model stores page file names. Files map directly to CKAssets later.
- The schema is versioned with `VersionedSchema` and a migration plan from v1, so future changes are explicit migrations.
- **Storage access goes through one place (a `ReceiptStore` actor/service).** Views never write SwiftData or image files directly. That single place is where the sync engine will hook in to record pending changes.

### Models (v1)

- **Receipt:** id, collectionID, createdAt, modifiedAt, purchaseDate?, merchantName?, merchantAddress?, latitude?, longitude?, total (Decimal?), currencyCode (default from device locale), recognizedText (default ""), pageFileNames ([String]), barcodes ([DetectedBarcode], Codable value: symbology, payload, pageIndex, normalized bounding box), preferredBarcodeIndex?, returnByDate?, returnStatus (open/returned/kept/none), notes?, needsReview (Bool), userEditedFields (set of field names), tagNames ([String])
- **Tags are stored as names on the receipt, not as a separate model** (my call). This means no relationship that would have to cross between Mine and Family in CloudKit, and "HSA" matches everywhere. Tag colors and the tag list come from a small per-user preference: the starter tags plus any the user creates.
- **MerchantPolicy:** id, collectionID, normalizedMerchantName, returnWindowDays

### Data safety before CloudKit
- The app's data lives in Application Support, which is included in the iPhone's iCloud Backup.
- **Export all / Import** (Settings, phase 1). Export writes a versioned, lossless archive to Files: a folder with every image, plus `receipts.json` containing all fields (ids, tags, barcodes, return status, edited fields, store policies), and a human-readable CSV. Import restores an archive, merging by receipt id, so importing twice creates no duplicates. (My call.) This is the safety net for three things: accidentally deleting the free-signed app; the move from the free personal team to a paid team, which may force a reinstall under a different signing team or bundle ID and leave the old app's data unreachable; and any future migration.

## Phases

1. **Core (phase 1), on iPhone, iPad and Mac from the start:** capture (camera on iPhone/iPad; Continuity Camera, Files and drag-and-drop on Mac), text recognition and extraction, list, search, detail, edit, tags, barcode display, map preview, return-by date with reminders, per-store return memory, Scan Receipt intent and Shortcut, Settings, Export all, app icon.
2. **System polish:** Control Center control (it only launches the app), Find Receipt intent, Spotlight indexing.
3. **More ways in:** import from Photos and Files. (The share sheet extension needs App Groups, so it waits for a paid account.)
4. **Paid account:** Home Screen widgets such as "Return soon". These need App Groups so the widget can read the data, which means a planned one-time move of the SwiftData store and the image folder into the group container. Keep all file paths behind `ReceiptStore` so that move is a single change.
5. **CloudKit (paid account):** a CKSyncEngine-based sync layer for both the private database (Mine) and a shared zone with a CKShare (Family), including inviting family members. Recommendation: use one CKSyncEngine layer for both, rather than SwiftData's built-in private sync plus a separate engine for Family. One engine is one system to reason about, and moving a receipt between Mine and Family stays a single code path. Final decision at phase 4.
6. **Later ideas:** structured item-by-item parsing, warranty expiry reminders, a tax/HSA export by year.

## Decided by the user
- Apple-native, "gold standard" in Apple's eyes. A modern iOS 27 app that resizes to any window and also installs on iPad and Mac.
- Main devices: iPhone 15 Pro or newer.
- Returns are the main use. Tags (e.g. HSA) for other purposes.
- The app opens to the list, not the camera. Shortcuts provide fast capture.
- Typing is always optional.
- Map preview of the store's location.
- Barcode pulled from the receipt for the cashier to scan.
- Return-window reminders.
- Items on the receipt are searchable.
- Storage: SwiftData, with CloudKit added later and no rework.
- App icon: a barcode with a red horizontal scanner line.

## Calls made by Claude (check these)
- One multiplatform SwiftUI target (native Mac, not "Designed for iPad"). Swift 6, no third-party dependencies.
- Mac capture through Continuity Camera, Files and drag-and-drop.
- Every barcode is stored, with the transaction-style code as the guess and the user able to choose.
- Tags are plain names shared across collections. Store return policies apply to both collections.
- Export/Import in phase 1, as a lossless versioned archive.
- Widgets wait for the paid account (they need App Groups).
- Formats: US receipts and USD first. Currency is still stored per receipt, so other currencies can be added without a schema change.
- Reminders: 3 days before plus the morning of the return-by date.

## Left to the builder
- Project/module structure, naming, and test layout (Swift Testing). Unit tests are expected for extraction heuristics, the return-date calculation, merchant name normalization, and the storage layer.
- Exact heuristics for the fallback extraction.
- Visual details within Apple's Human Interface Guidelines.
- Whether the merchant-name map suggestion lands in phase 1 or later.
