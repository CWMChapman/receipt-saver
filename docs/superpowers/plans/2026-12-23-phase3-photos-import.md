# Photos Import Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Choose photos of receipts and get one cropped, straightened receipt per photo.

**Architecture:** `ReceiptCropper` in ReceiptProcessing turns a photo into a page image; its geometry is a pure function. The app adds a `photosPicker` to the existing capture modifier and feeds the results to `WindowState.ingest(pages:in:)`.

**Tech Stack:** Vision, Core Image, PhotosUI, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-12-23-phase3-photos-import-design.md`

## Global Constraints

- iOS and macOS 27, Swift 6, no new dependencies, no photo library permission.
- Confidence ≥ 0.6; area 0.03–0.85; margin 0.01 and limit 0.15 of the longer side.
- User-visible strings are in the string catalog.

## Review Focus

- Text crossing an edge: the crop takes in the whole line (Task 1).
- Text elsewhere on the table: ignored (Task 1).
- Receipt running off the photo: nothing of it is lost (Task 1).
- A photo that can't be read among good ones: the others are imported, and one message says so (Task 2, by hand).
- A scan request while the picker is open: the picker closes, then the scanner opens (Task 2, by hand).

### Task 1: ReceiptCropper

**Files:** Create `Sources/ReceiptProcessing/ReceiptCropper.swift`; test `Tests/ReceiptProcessingTests/ReceiptCropperTests.swift` (in `Packages/ReceiptKit`).

**Interfaces:** Produces `public struct ReceiptCropper: Sendable { public init(); public func crop(_ photo: CGImage) async -> CGImage }`, and `struct Outline { topLeft, topRight, bottomRight, bottomLeft: CGPoint }` with `func expanded(toInclude text: [Outline], in size: CGSize) -> Outline?`.

- [ ] Write failing tests. Geometry: a plain outline moves out by the margin; crossing text is taken in; outside text is ignored; needing more than the limit gives nil. Rendered: a turned receipt on a table comes out upright with all its text; a blank photo and a flat receipt come back at their own size.
- [ ] Run them and see them fail. Implement. Run the package's tests. Commit.

### Task 2: Choose from Photos

**Files:** Modify `ReceiptSaver/Capture/ImportHandling.swift` (picker, `ingest(photos:in:)`), `WindowState.swift` (`isPhotosPickerPresented`, `isImportingPhotos`, `choosePhotos()`), `ReceiptSaverApp.swift` (menu), `Views/ReceiptListView.swift` (toolbar, progress), `Localizable.xcstrings`.

**Interfaces:** Consumes `ReceiptCropper().crop(_:)`.

- [ ] Implement, build for iOS and macOS, sync the string catalog, and check in the Simulator: several photos, an unreadable one, a screenshot, and a scan request with the picker open. Commit.
