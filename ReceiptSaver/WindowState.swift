import CoreGraphics
import Foundation
import Observation
import SwiftUI
import ReceiptCore

/// UI state for one window: what it shows and what it presents. Each `RootSplitView`
/// owns one, and publishes it with `.focusedSceneValue` so the Receipt menu acts on
/// the key window.
@MainActor
@Observable
final class WindowState {
    var filter = ReceiptFilter()
    var selection: UUID?
    var sidebarSelection: SidebarItem? = .all {
        didSet { sidebarSelection?.apply(to: &filter) }
    }
    /// The receipt awaiting delete confirmation; this window shows the dialog.
    var pendingDeletion: UUID?
    /// Presents the document scanner (iPhone and iPad).
    var isScannerPresented = false
    /// Presents the file importer.
    var isImporterPresented = false
    /// Presents the photo picker.
    var isPhotosPickerPresented = false
    /// How many batches of photos are being loaded, which can take a while from iCloud.
    var photoImports = 0
    /// How many of `openSheets` are the photo picker, open or still closing.
    var openPhotosPickers = 0
    /// How many sheets and covers are open: those marked `closesForRequests()` and the photo picker.
    var openSheets = 0
    /// Tells them to close, because a request is waiting.
    private(set) var sheetsShouldClose = false
    /// The edit sheet is open and something in it was changed. Requests from outside wait
    /// for it to close, since showing another receipt would discard the edits.
    var hasUnsavedEdits = false

    /// Scan Receipt (toolbar, ⌘N). Where there's no document camera (the Mac, the
    /// Simulator) it opens the file importer instead.
    func scanReceipt() {
        #if os(iOS)
        if DocumentScannerView.isSupported {
            isScannerPresented = true
        } else {
            isImporterPresented = true
        }
        #else
        isImporterPresented = true
        #endif
    }

    /// Import (toolbar, ⌘I).
    func importReceipts() {
        isImporterPresented = true
    }

    /// Choose from Photos (toolbar, ⇧⌘I).
    func choosePhotos() {
        isPhotosPickerPresented = true
    }

    /// Asks for confirmation of deleting `id`, or the selection if nil.
    func requestDelete(_ id: UUID? = nil) {
        pendingDeletion = id ?? selection
    }

    /// Deletes after confirmation and clears the selection if it was that receipt.
    func confirmDelete(_ id: UUID, in app: AppModel) async {
        if await app.delete(id), selection == id {
            selection = nil
        }
    }

    /// Saves captured pages and selects the new receipt in this window.
    func ingest(pages: [CGImage], in app: AppModel) async {
        if let id = await app.ingest(pages: pages) {
            selection = id
        }
    }

    /// After a tag was renamed or deleted (Settings): a filter on it follows a rename, or
    /// falls back to All if the tag is gone. `TagLibrary.rename` keeps the tag's position,
    /// so the same index in a list of the same length is the new name; anything else
    /// counts as a delete. Also handles a filter with no sidebar selection (compact width).
    func tagLibraryChanged(from old: [TagPreference], to new: [TagPreference]) {
        guard let current = filter.tag, !new.contains(where: { $0.name == current }) else { return }
        let renamed: String? = if old.count == new.count,
                                  let i = old.firstIndex(where: { $0.name == current }) {
            new[i].name
        } else {
            nil
        }
        let item: SidebarItem = renamed.map(SidebarItem.tag) ?? .all
        if sidebarSelection != nil {
            sidebarSelection = item
        } else {
            item.apply(to: &filter)
        }
    }

    /// Takes over any pending one-shot request from `AppModel` and clears it there.
    /// Call only from the active window, and again when a sheet closes: until then the
    /// request stays pending, since a sheet would hide the result and block the scanner.
    func consumeRequests(from app: AppModel) {
        guard app.hasPendingRequest, !hasUnsavedEdits else { return }
        sheetsShouldClose = openSheets > 0
        guard !sheetsShouldClose else { return }
        if let id = app.requestedSelection {
            app.requestedSelection = nil
            sidebarSelection = .all
            filter.text = ""
            selection = id
        }
        if let text = app.requestedSearch {
            app.requestedSearch = nil
            sidebarSelection = .all
            selection = nil
            filter.text = text
        }
        if app.scanRequested {
            app.scanRequested = false
            scanReceipt()
        }
        if app.importRequested {
            app.importRequested = false
            importReceipts()
        }
    }
}

extension View {
    /// For the content of a sheet or cover: closes it when a request from outside the window
    /// arrives, unless there are unsaved edits.
    func closesForRequests() -> some View {
        modifier(ClosesForRequests())
    }
}

private struct ClosesForRequests: ViewModifier {
    /// Nil outside a main window (previews, the Mac's Settings window).
    @Environment(WindowState.self) private var window: WindowState?
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .onAppear { window?.openSheets += 1 }
            .onDisappear { window?.openSheets -= 1 }
            .onChange(of: window?.sheetsShouldClose) { _, shouldClose in
                if shouldClose == true { dismiss() }
            }
    }
}

extension FocusedValues {
    /// The key window's state, for the Receipt menu.
    @Entry var windowState: WindowState?
}
