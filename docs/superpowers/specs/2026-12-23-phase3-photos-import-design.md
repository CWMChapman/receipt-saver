# Receipt Saver — Phase 3 Design: Import from Photos

Date: 2026-12-23. Builds on `2026-12-20-receipt-saver-design.md` and Phase 2. Importing from Files, the other half of the roadmap's Phase 3, already works.

## Intent

A receipt that was photographed instead of scanned should get into the app without a detour through Files, and end up looking and reading like a scan.

## Goals

- "Choose from Photos" on iPhone, iPad and Mac, with several photos at a time.
- **One receipt per photo** (user's decision), as when importing files.
- When the receipt's edges are clearly found, the photo is cropped and straightened. Otherwise the whole photo is kept.
- The app sees only the photos chosen and never asks for access to the library.

## Non-goals

- Combining photos of a long receipt into one, finding receipts in the library automatically, adjusting a crop by hand, sharing from Photos (needs App Groups).
- Cropping imported files, drops or Continuity Camera scans.

## Anti-goals

- **Losing part of a receipt.** The app keeps only the cropped image, so a crop must never cut through text. A photo with some table in it is fine; one without its date is not.

## Approaches

1. **Apple's picker (chosen).** No permission, same on all three platforms.
2. Searching the library for receipts: needs access to every photo and will pick up other things.
3. Share extension: needs App Groups.

## Cropping

Vision's document segmentation was tried on composites: a made-up receipt in five positions on four surfaces, and four real scans in two positions. It found the outline in all 28. It found nothing in a screenshot, an empty table, or a flat image of a receipt. But on a crumpled receipt the outline cut off the left edge, with the start of the date.

- Use the outline only with a confidence of at least 0.6 and an area of 3–85% of the photo. Above that the photo is already as good as cropped.
- Move each edge out by 1% of the photo's longer side, and further where a line of text or a barcode crosses it, to take in all of it plus that margin. If an edge would have to move more than 15% of the longer side, keep the whole photo.
- Lines above or below the outline, in its column, belong to the receipt too: the outline can stop at something lying across it or at a printed header. The crop takes them in, or the whole photo is kept if they are too far away.
- An outline that can't be a rectangle seen at an angle (a corner outside 60–120°, or opposite sides differing by more than 2.5×) is around several things: keep the whole photo.
- Keep the whole photo too if a barcode, or more than a fifth of the text (and at least three pieces), is elsewhere in it: the outline may be around the wrong thing. A word or two on the table is ignored.
- Known limit: a logo or handwriting outside the outline isn't recognized as text and can be cut off.
- Where the crop reaches past the photo's own edge, it is filled with white.
- Any failure keeps the whole photo.

## Behaviour

- Toolbar menu item next to Import, and Receipt ▸ Choose from Photos (⇧⌘I) on iPad and Mac.
- While photos load (iCloud may have to download them) the list shows "Importing photos…".
- Photos that can't be read are skipped and counted in one message, like files.
- The last photo's receipt is selected.
- The picker closes for a request from outside the window, like other sheets.
