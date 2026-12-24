import SwiftUI
import SwiftData
import OSLog
import ReceiptCore
import ReceiptProcessing

/// The detail column: the selected receipt, or an empty state.
struct ReceiptDetailView: View {
    let receiptID: UUID?

    var body: some View {
        if let receiptID {
            ReceiptDetailContent(receiptID: receiptID)
                .id(receiptID)
        } else {
            ContentUnavailableView(
                "No Receipt Selected",
                systemImage: "doc.text",
                description: Text("Choose a receipt to see its details."))
        }
    }
}

/// Reads the receipt with `@Query`; every change goes through `AppModel`'s `ReceiptStore`.
private struct ReceiptDetailContent: View {
    let receiptID: UUID

    @Environment(AppModel.self) private var app
    @Environment(WindowState.self) private var window
    @Query private var matches: [Receipt]
    @State private var isEditing = false
    @State private var isShowingBarcode = false
    /// The page tapped to open the receipt full screen; nil while it isn't open.
    @State private var openedPage: Int?

    private static let logger = Logger(subsystem: "ReceiptSaver", category: "Detail")

    init(receiptID: UUID) {
        self.receiptID = receiptID
        _matches = Query(filter: #Predicate<Receipt> { $0.id == receiptID })
    }

    var body: some View {
        if let receipt = matches.first {
            details(receipt)
        } else {
            ContentUnavailableView(
                "Receipt Not Found",
                systemImage: "doc.text",
                description: Text("It may have been deleted."))
        }
    }

    /// A new receipt still being read for the first time: its fields aren't filled in yet,
    /// so a spinner shows in their place. A receipt being read again keeps showing its values.
    private func isReading(_ receipt: Receipt) -> Bool {
        receipt.processedAt == nil && app.isProcessing(receipt.id)
    }

    private var isShowingPages: Binding<Bool> {
        Binding(get: { openedPage != nil }, set: { if !$0 { openedPage = nil } })
    }

    private func details(_ receipt: Receipt) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if isReading(receipt) {
                    ReadingReceiptCard()
                } else if receipt.needsReview {
                    CheckDetailsBanner(
                        onConfirm: { markReviewed(receipt.id) },
                        onEdit: { isEditing = true })
                }
                ReceiptPagesView(pageURLs: pageURLs(receipt)) { openedPage = $0 }
                    .containerRelativeFrame(.vertical) { length, _ in length * 0.55 }
                if !isReading(receipt) {
                    header(receipt)
                    ReturnSection(receiptID: receipt.id)
                    WarrantySection(receiptID: receipt.id, purchaseDate: receipt.purchaseDate, until: receipt.warrantyUntil)
                    if let total = receipt.total,
                       let items = ReceiptItems.parse(receipt.recognizedText, total: total) {
                        ItemsSection(items: items, currencyCode: receipt.currencyCode)
                    }
                    if !receipt.barcodes.isEmpty {
                        Button {
                            isShowingBarcode = true
                        } label: {
                            Label("Show Barcode", systemImage: "barcode")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .accessibilityHint("Shows the barcode large for the cashier to scan")
                    }
                    if let latitude = receipt.latitude, let longitude = receipt.longitude {
                        StoreMapPreview(latitude: latitude, longitude: longitude, merchantName: receipt.merchantName)
                    }
                    TagChipsView(tagNames: receipt.tagNames) { setTags($0, on: receipt.id) }
                    NotesEditor(receiptID: receipt.id, savedNotes: receipt.notes)
                }
            }
            .padding()
        }
        .navigationTitle(receipt.merchantName.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "Receipt"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbar(receipt) }
        .sheet(isPresented: $isEditing) {
            ReceiptEditView(receipt: receipt)
                .closesForRequests()
        }
        #if os(iOS)
        .fullScreenCover(isPresented: isShowingPages) {
            ReceiptPagesFullScreenView(pageURLs: pageURLs(receipt), startPage: openedPage ?? 0)
                .closesForRequests()
        }
        .fullScreenCover(isPresented: $isShowingBarcode) {
            BarcodeFullScreenView(receiptID: receipt.id)
                .closesForRequests()
        }
        #else
        .sheet(isPresented: isShowingPages) {
            ReceiptPagesFullScreenView(pageURLs: pageURLs(receipt), startPage: openedPage ?? 0)
                .closesForRequests()
                .frame(minWidth: 700, idealWidth: 900, minHeight: 700, idealHeight: 1000)
        }
        .sheet(isPresented: $isShowingBarcode) {
            BarcodeFullScreenView(receiptID: receipt.id)
                .closesForRequests()
                .frame(minWidth: 480, minHeight: 420)
        }
        #endif
    }

    private func header(_ receipt: Receipt) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    merchant(receipt)
                    Spacer(minLength: 12)
                    total(receipt)
                }
                VStack(alignment: .leading, spacing: 4) {
                    merchant(receipt)
                    total(receipt)
                }
            }
            Text(dateLine(receipt))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func merchant(_ receipt: Receipt) -> some View {
        Group {
            if let name = receipt.merchantName, !name.isEmpty {
                Text(verbatim: name)
            } else {
                Text("Unknown Store")
            }
        }
        .font(.title.bold())
    }

    @ViewBuilder
    private func total(_ receipt: Receipt) -> some View {
        if let total = receipt.total {
            Text(total, format: .currency(code: receipt.currencyCode))
                .font(.title2.monospacedDigit())
        }
    }

    /// "Dec 18, 2026 · Mine", or the scan date when there's no purchase date.
    private func dateLine(_ receipt: Receipt) -> String {
        let collection = switch receipt.collection {
        case .personal: String(localized: "Mine")
        case .family: String(localized: "Family")
        }
        if let date = receipt.purchaseDate {
            return String(localized: "\(date.formatted(date: .abbreviated, time: .omitted)) · \(collection)")
        }
        let scanned = receipt.createdAt.formatted(date: .abbreviated, time: .omitted)
        return String(localized: "Scanned \(scanned) · \(collection)")
    }

    @ToolbarContentBuilder
    private func toolbar(_ receipt: Receipt) -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button("Edit") { isEditing = true }
                .accessibilityLabel("Edit Receipt")
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                ShareLink(
                    item: ReceiptPDF(receipt: receipt, imageStore: app.imageStore),
                    preview: SharePreview(Text(verbatim: ReceiptPDF.fileName(for: receipt)))
                ) {
                    Label("Share PDF", systemImage: "square.and.arrow.up")
                }
                .disabled(receipt.pageFileNames.isEmpty)
                Button {
                    app.enqueueProcessing(receipt.id)
                } label: {
                    Label("Read Receipt Again", systemImage: "text.viewfinder")
                }
                .disabled(receipt.pageFileNames.isEmpty)
                .accessibilityHint("Reads the store, date, total, barcodes and address from the photos again. Details you edited are kept.")
                // "Move to…" stays hidden until Family exists (phase 5).
                Divider()
                Button(role: .destructive) {
                    window.requestDelete(receipt.id)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
            .accessibilityLabel("More Actions")
        }
    }

    // MARK: - Helpers

    private func pageURLs(_ receipt: Receipt) -> [URL] {
        receipt.pageFileNames.map { app.imageStore.url(for: $0, receipt: receipt.id) }
    }

    private func markReviewed(_ id: UUID) {
        let store = app.store
        Task {
            do {
                try await store.markReviewed(id)
            } catch {
                Self.logger.error("markReviewed failed: \(error, privacy: .private)")
                app.lastError = String(localized: "The receipt couldn't be updated.")
            }
        }
    }

    private func setTags(_ names: [String], on id: UUID) {
        let store = app.store
        Task {
            do {
                try await store.setTags(names, on: id)
            } catch {
                Self.logger.error("setTags failed: \(error, privacy: .private)")
                app.lastError = String(localized: "The tags couldn't be saved.")
            }
        }
    }
}

/// Shown while the extracted fields are unconfirmed suggestions.
/// Shown instead of the receipt's fields while it is read for the first time.
private struct ReadingReceiptCard: View {
    var body: some View {
        HStack(spacing: 12) {
            ProgressView()
            VStack(alignment: .leading, spacing: 2) {
                Text("Reading receipt…")
                    .font(.headline)
                Text("The store, date and total will appear here.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}

private struct CheckDetailsBanner: View {
    let onConfirm: () -> Void
    let onEdit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Check details", systemImage: "exclamationmark.bubble")
                .font(.headline)
            Text("The store, date and total were read automatically and may be wrong.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            AdaptiveStack(spacing: 12) {
                Button("Looks Good", action: onConfirm)
                    .buttonStyle(.borderedProminent)
                    .accessibilityHint("Marks the details as checked")
                Button("Edit", action: onEdit)
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Edit Details")
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.blue.opacity(0.1), in: .rect(cornerRadius: 12))
    }
}

/// Notes, saved through `applyUserEdits` a moment after typing stops, on Return, and when
/// the view goes away. External changes show when the field isn't being edited.
private struct NotesEditor: View {
    let receiptID: UUID
    let savedNotes: String?

    @Environment(AppModel.self) private var app
    @State private var draft = ""
    @State private var lastSaved: String?
    @FocusState private var isFocused: Bool

    private static let logger = Logger(subsystem: "ReceiptSaver", category: "Notes")

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Notes")
                .font(.headline)
            TextField("Add a note", text: $draft, axis: .vertical)
                .lineLimit(3...)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .accessibilityLabel("Notes")
                .onSubmit { save() }
        }
        .onAppear {
            draft = savedNotes ?? ""
            lastSaved = normalized(savedNotes ?? "")
        }
        .onChange(of: savedNotes) { _, notes in
            lastSaved = normalized(notes ?? "")
            if !isFocused { draft = notes ?? "" }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused { save() }
        }
        .task(id: draft) {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            save()
        }
        .onDisappear { save() }
    }

    private func normalized(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private func save() {
        let notes = normalized(draft)
        guard notes != lastSaved else { return }
        lastSaved = notes
        var edits = FieldEdits()
        edits.notes = .some(notes)
        let store = app.store
        let id = receiptID
        Task {
            do {
                try await store.applyUserEdits(edits, to: id)
            } catch ReceiptStoreError.notFound {
                // Deleted while the note was pending; nothing to save.
            } catch {
                Self.logger.error("Saving notes failed: \(error, privacy: .private)")
                app.lastError = String(localized: "The note couldn't be saved.")
            }
        }
    }
}
