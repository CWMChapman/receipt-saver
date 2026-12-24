# iCloud sync and Family sharing (draft, needs decisions)

**Status:** a proposal. Nothing is built. It needs a paid developer account, an iCloud container registered on it, and the answers below.

**Why:** the same receipts on iPhone, iPad and Mac, and one Family collection two people can both add to and use at the return counter. A lost phone stops meaning lost receipts.

## Decisions for you
1. **Who syncs Mine?** Proposed: everything syncs as soon as this version is installed and the device is signed in to iCloud, with a switch in Settings to turn it off. Alternative: off until turned on.
2. **What may family members do?** Proposed: everyone invited can add, edit and delete Family receipts. Alternative: only the person who added a receipt can delete it.
3. **When someone leaves Family,** proposed: the receipts stay with the owner, and the person leaving loses them. Alternative: they keep a copy.
4. **Two people edit the same receipt offline.** Proposed: the newest change to each field wins, so one correcting the total and the other adding a note both survive. Alternative: the newest whole receipt wins, simpler but it drops the other person's edit.

## How it would work
- **One `CKSyncEngine` per database:** private for Mine, shared for Family. This follows the original design's recommendation, over SwiftData's own sync, which can't share.
- **Zones:** `personal` in the private database. `family` in the owner's private database with a zone-wide share; the others see it in their shared database. These match the two collection IDs already stored.
- **Records:** `Receipt` and `MerchantPolicy`, named by the existing `id`. Each page is its own `Page` record with a `CKAsset`, so editing a note never uploads images again. Thumbnails are made on each device.
- **Hook:** `ReceiptStore.save()` already sees every change. It would write the pending record IDs in the same save, so a crash between saving and queuing can't lose a change. The `changes` stream alone isn't enough for that.
- **Incoming changes** go through `ReceiptStore` too, marked as remote so they aren't sent back. Spotlight, the widget and reminders already follow the store.
- **Moving a receipt to Family** is a copy into the other zone, then a delete from the first, in that order.
- **Reminders** are scheduled on each device, so both people get them for Family receipts.

## What the database needs
- Per field, when it last changed (for decision 4), each record's CloudKit system fields, pending changes, and a list of deletions not yet sent.
- This would be schema version 3. All additions are optional or have defaults, so it upgrades as version 2 does.

## Risks, and how each is handled
| Risk | Handling |
|---|---|
| First sync on two devices that both imported the same archive | Records have the same `id`, so they merge instead of doubling |
| The same paper receipt scanned on two devices | Two receipts. Not merged automatically |
| A receipt deleted on one device and edited on another | The deletion wins, but an archive is unaffected |
| iCloud full or signed out | The app keeps working locally and says so in Settings, once, not in alerts |
| Signing out of iCloud, or into another account | Local receipts stay. Nothing is uploaded to a different account without asking |
| Another app version that doesn't know a field | Unknown fields are kept when a record is written back |
| A bug that deletes everywhere | Before the first sync the app writes a full export next to its database |

## Order of work
1. Version 3 of the database, pending changes and field times. Tested without iCloud.
2. Mine across your own devices.
3. Family: inviting, accepting, leaving.
4. Settings, status and error texts.

Steps 2 and 3 can only be tested with real devices signed in to iCloud, and step 3 needs a second Apple account.

## Not included
Android or web access, more than one shared collection, comments, a history of changes.
