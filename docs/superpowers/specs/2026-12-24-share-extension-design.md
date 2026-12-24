# Share to Receipt Saver

**Why:** receipts arrive in Mail, Photos, Files and Safari. Sharing one should be enough.

- "Receipt Saver" appears in the share sheet on iPhone and iPad for images and PDFs, up to several at once. Not for anything else. The Mac has drag and drop and Import.
- The extension copies the files into `Inbox` in the App Group, says "Saved", and closes by itself. It never decodes them, so large photos can't exceed its memory limit.
- The app imports the inbox whenever it becomes active: one receipt per file (a PDF's pages stay together), and photos cropped as in Choose from Photos. A file is removed only after its receipt is saved. One that can't be read, or that was being read when the app last ended, is set aside instead of tried again at every launch. Settings lists those, to try again, save elsewhere or delete.
- Nothing already open is replaced; the new receipts appear in the list.
- Not included: choosing a collection or tags while sharing, and reading the receipt before the app is opened.
- Considered: importing inside the extension. It would need the database in the App Group and two processes writing to it.
