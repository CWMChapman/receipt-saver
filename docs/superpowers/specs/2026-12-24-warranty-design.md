# Warranty reminders

**Why:** a receipt also proves when something was bought. The reminder is for looking the item over while it can still be claimed.

- A receipt can have a "warranty until" date. In the detail view, "Set Warranty" offers 1, 2, 3 or 5 years from the purchase date (when there is one), another date, or none.
- A notification at 9 AM, 30 days before the end, and another 7 days before. Only the next one is ever pending; the second is scheduled when the app is next opened after the first.
- iOS allows 64 pending notifications per app. The 25 soonest returns (2 each) and the 10 soonest warranties (1 each) make 60. Later ones move up as earlier ones pass.
- The date doesn't move if the purchase date is edited later. It isn't read from the receipt: they rarely say.
- The database gets its first new version: one optional field, nothing else. Existing receipts are carried over with no warranty. An older version of the app can't open the database afterwards. Export All includes the field; older exports still import.
- Not included: warranties per item, per-store defaults, a list of warranties.
