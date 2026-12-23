import SwiftUI
import SwiftData
import ReceiptCore

/// The receipts matching the sidebar filter and search text, grouped for display:
/// "Return soon" first (soonest return-by first), then one section per month,
/// newest month first. A receipt appears in exactly one section.
struct ReceiptSections {
    struct Month: Identifiable {
        let start: Date
        let receipts: [Receipt]
        var id: Date { start }
        var title: String { start.formatted(.dateTime.month(.wide).year()) }
    }

    let returnSoon: [Receipt]
    let months: [Month]

    var isEmpty: Bool { returnSoon.isEmpty && months.isEmpty }

    /// In the Return soon sidebar view (`filter.returnableOnly`) every receipt is
    /// returnable, so they form one list ordered by return-by and no month sections.
    init(receipts: [Receipt], filter: ReceiptFilter, now: Date, calendar: Calendar = .current) {
        // This runs on every keystroke in the search field, over every receipt: the filter
        // is prepared once, and each receipt is checked for "return soon" once.
        let matcher = ReceiptSearch.Matcher(filter: filter, now: now)
        var soon: [Receipt] = []
        var rest: [Receipt] = []
        for receipt in receipts where matcher.matches(receipt) {
            if matcher.isReturnSoon(receipt) {
                soon.append(receipt)
            } else {
                rest.append(receipt)
            }
        }
        returnSoon = soon.sorted { ($0.returnByDate ?? .distantFuture) < ($1.returnByDate ?? .distantFuture) }

        if filter.returnableOnly {
            months = []
            return
        }
        // Receipts cluster in a few months, so the calendar is asked once per month, not per receipt.
        var knownMonths: [DateInterval] = []
        let grouped = Dictionary(grouping: rest) { receipt -> Date in
            let date = Self.sortDate(receipt)
            if let known = knownMonths.first(where: { $0.start <= date && date < $0.end }) {
                return known.start
            }
            guard let month = calendar.dateInterval(of: .month, for: date) else { return date }
            knownMonths.append(month)
            return month.start
        }
        months = grouped
            .map { start, receipts in
                Month(start: start, receipts: receipts.sorted { Self.sortDate($0) > Self.sortDate($1) })
            }
            .sorted { $0.start > $1.start }
    }

    static func sortDate(_ receipt: Receipt) -> Date {
        receipt.purchaseDate ?? receipt.createdAt
    }
}

struct ReceiptListView: View {
    @Environment(AppModel.self) private var app
    @Environment(WindowState.self) private var window
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @Query(sort: \Receipt.createdAt, order: .reverse) private var receipts: [Receipt]

    var body: some View {
        @Bindable var window = window
        let sections = ReceiptSections(receipts: receipts, filter: window.filter, now: .now)

        List(selection: $window.selection) {
            if !sections.returnSoon.isEmpty {
                if window.filter.returnableOnly {
                    rows(sections.returnSoon)
                } else {
                    Section("Return soon") {
                        rows(sections.returnSoon)
                    }
                }
            }
            ForEach(sections.months) { month in
                Section {
                    rows(month.receipts)
                } header: {
                    Text(verbatim: month.title)
                }
            }
        }
        .overlay {
            if sections.isEmpty {
                emptyState
            }
        }
        .safeAreaInset(edge: .bottom) {
            if window.isImportingPhotos {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Importing photos…")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(8)
                .accessibilityElement(children: .combine)
            }
        }
        .receiptDropDestination(window: window, app: app)
        .searchable(text: $window.filter.text, prompt: Text("Search store, item, amount"))
        .navigationTitle(SidebarItem(filter: window.filter).title)
        .toolbar {
            #if os(iOS)
            if horizontalSizeClass == .compact {
                // iPhone: search on the left of the bottom bar, Scan on the right within thumb reach.
                DefaultToolbarItem(kind: .search, placement: .bottomBar)
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) { scanButton }
            } else {
                ToolbarItem(placement: .primaryAction) { scanButton }
            }
            #else
            ToolbarItem(placement: .primaryAction) { scanButton }
            #endif
            ToolbarItem(placement: .secondaryAction) {
                Button {
                    window.importReceipts()
                } label: {
                    Label("Import", systemImage: "square.and.arrow.down")
                }
            }
            ToolbarItem(placement: .secondaryAction) {
                Button {
                    window.choosePhotos()
                } label: {
                    Label("Choose from Photos", systemImage: "photo.on.rectangle")
                }
            }
        }
    }

    private var scanButton: some View {
        Button {
            window.scanReceipt()
        } label: {
            Label("Scan Receipt", systemImage: "doc.viewfinder")
        }
    }

    private func rows(_ receipts: [Receipt]) -> some View {
        ForEach(receipts, id: \.id) { receipt in
            ReceiptRow(receipt: receipt, thumbnailURL: app.imageStore.thumbnailURL(for: receipt.id),
                       isReading: receipt.processedAt == nil && app.isProcessing(receipt.id))
                .tag(receipt.id)
                // Drag a receipt out (iPad, Mac) as its PDF; written only when dropped.
                .draggable(ReceiptPDF(receipt: receipt, imageStore: app.imageStore))
                .contextMenu {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        window.requestDelete(receipt.id)
                    }
                }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !window.filter.text.trimmingCharacters(in: .whitespaces).isEmpty {
            ContentUnavailableView.search(text: window.filter.text)
        } else if receipts.isEmpty {
            ContentUnavailableView {
                Label("No Receipts", systemImage: "doc.text.magnifyingglass")
            } description: {
                Text("Scan or import a receipt to get started.")
            }
        } else {
            ContentUnavailableView {
                Label("No Receipts Here", systemImage: "tray")
            } description: {
                Text("No receipts match this view.")
            }
        }
    }
}

#if DEBUG
#Preview("List with sample data") {
    NavigationStack {
        ReceiptListView()
    }
    .environment(SampleData.appModel)
    .environment(WindowState())
    .modelContainer(SampleData.appModel.modelContainer)
}
#endif
