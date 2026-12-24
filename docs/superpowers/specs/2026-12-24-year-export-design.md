# Export a year (tax, HSA)

**Why:** at tax time, or to claim from an HSA, you need one year's receipts, often just one tag, with a total and the images, in files anyone can open.

- Settings, Data, "Export a Year…": pick a year that has receipts and a tag or All Tags, then a folder.
- The result is a folder such as `HSA Receipts 2026` holding one PDF per receipt (`2026-03-04 Jysk.pdf`, all its pages) and `Summary.csv`: date, store, total, currency, status, tags, notes, file, then one total line per currency. Returned purchases are listed and marked, but not in the totals; nor is a refund receipt that belongs to one. Amounts are never converted or added across currencies.
- The year is the purchase date's, in the device's time zone. Receipts without a purchase date can't be placed in a year, so they are left out and the result says how many. Receipts without a total are listed with it blank and also counted.
- It is separate from Export All, which is the lossless backup that Import reads. This one can't be imported.
- Not included: tax categories, currency conversion, item-by-item amounts.
- Considered: one PDF with everything. Harder to match a line to its receipt, and large.
