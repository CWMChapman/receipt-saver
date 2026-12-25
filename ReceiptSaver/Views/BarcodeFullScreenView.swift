import SwiftUI
import SwiftData
import CoreGraphics
import OSLog
import ReceiptCore
import ReceiptProcessing

/// The receipt's barcode, large and black on white for a cashier's scanner, with the screen
/// at full brightness (iPhone and iPad). With several codes it starts on the preferred one
/// and lets the user swipe between them and choose which one shows first next time.
/// Done closes it, and on iPhone and iPad so does pulling it down, like the full-screen receipt.
/// Reads the receipt by id with `@Query`: if it is deleted while showing (e.g. in another
/// window), the view closes instead of reading a deleted model.
struct BarcodeFullScreenView: View {
    let receiptID: UUID

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query private var matches: [Receipt]
    /// The code showing; nil until the user moves, meaning the preferred one.
    @State private var chosen: Int?
    @State private var errorMessage: String?
    @State private var closing = PullToClose()

    private static let logger = Logger(subsystem: "ReceiptSaver", category: "Barcode")

    init(receiptID: UUID) {
        self.receiptID = receiptID
        _matches = Query(filter: #Predicate<Receipt> { $0.id == receiptID })
    }

    /// The user's choice if still valid, else the best guess.
    static func preferredIndex(of receipt: Receipt) -> Int? {
        if let index = receipt.preferredBarcodeIndex, receipt.barcodes.indices.contains(index) {
            return index
        }
        return Barcodes.preferredIndex(receipt.barcodes)
    }

    private var receipt: Receipt? { matches.first }
    private var codes: [DetectedBarcode] { receipt?.barcodes ?? [] }

    private var current: Int {
        get { chosen ?? receipt.flatMap(Self.preferredIndex(of:)) ?? 0 }
        nonmutating set { chosen = newValue }
    }

    private var currentBinding: Binding<Int> {
        Binding(get: { current }, set: { current = $0 })
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .font(.headline)
                    .accessibilityLabel("Close Barcode")
            }
            if receipt == nil {
                Spacer() // Deleted; closing (below).
            } else if codes.isEmpty {
                ContentUnavailableView("No Barcode", systemImage: "barcode",
                                       description: Text("This receipt has no barcode."))
            } else {
                pager
                footer
            }
        }
        .padding()
        .foregroundStyle(.black)
        .tint(.blue)
        .contentShape(.rect)
        #if os(iOS)
        .gesture(PullDownGesture { closing.handle($0, dismiss: dismiss) })
        #endif
        .follows(closing, over: .white)
        .accessibilityAction(.escape) { dismiss() }
        .environment(\.colorScheme, .light)
        .boostsScreenBrightness()
        .onChange(of: codes.count) { _, count in
            if !codes.indices.contains(current) { current = max(0, count - 1) }
        }
        .onChange(of: matches.isEmpty) { _, isGone in
            if isGone { dismiss() }
        }
        .alert(
            "Something Went Wrong",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }),
            presenting: errorMessage
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message)
        }
    }

    @ViewBuilder
    private var pager: some View {
        #if os(iOS)
        TabView(selection: currentBinding) {
            ForEach(codes.indices, id: \.self) { index in
                BarcodeCard(code: codes[index], pageURL: pageURL(for: codes[index]))
                    .tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: codes.count > 1 ? .always : .never))
        .indexViewStyle(.page(backgroundDisplayMode: .always))
        #else
        if codes.indices.contains(current) {
            BarcodeCard(code: codes[current], pageURL: pageURL(for: codes[current]))
                .id(current)
        }
        if codes.count > 1 {
            HStack(spacing: 20) {
                Button {
                    current -= 1
                } label: {
                    Label("Previous Barcode", systemImage: "chevron.left")
                        .labelStyle(.iconOnly)
                }
                .disabled(current <= 0)
                Text("Barcode \(current + 1) of \(codes.count)")
                    .monospacedDigit()
                Button {
                    current += 1
                } label: {
                    Label("Next Barcode", systemImage: "chevron.right")
                        .labelStyle(.iconOnly)
                }
                .disabled(current >= codes.count - 1)
            }
        }
        #endif
    }

    @ViewBuilder
    private var footer: some View {
        if codes.count > 1, codes.indices.contains(current), let receipt {
            if current == Self.preferredIndex(of: receipt) {
                Label("Shown First", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("This barcode is shown first")
            } else {
                Button("Use This One") { usePreferred(current) }
                    .buttonStyle(.borderedProminent)
                    .accessibilityHint("Shows this barcode first next time")
            }
        }
    }

    private func pageURL(for code: DetectedBarcode) -> URL? {
        guard let receipt, receipt.pageFileNames.indices.contains(code.pageIndex) else { return nil }
        return app.imageStore.url(for: receipt.pageFileNames[code.pageIndex], receipt: receiptID)
    }

    private func usePreferred(_ index: Int) {
        let store = app.store
        let id = receiptID
        Task {
            do {
                try await store.setPreferredBarcode(index: index, on: id)
            } catch ReceiptStoreError.notFound {
                return // Deleted meanwhile; the view is closing.
            } catch {
                Self.logger.error("setPreferredBarcode failed: \(error, privacy: .private)")
                errorMessage = String(localized: "The barcode choice couldn't be saved.")
            }
        }
    }
}

/// One code at the largest whole-number scale that fits the width, or, for symbologies
/// Core Image can't draw, the code's region cropped from the page photo.
private struct BarcodeCard: View {
    let code: DetectedBarcode
    let pageURL: URL?

    @Environment(\.displayScale) private var displayScale
    @State private var width: CGFloat = 0
    @State private var prepared: Prepared?
    @State private var didFail = false

    private struct Prepared {
        let image: CGImage
        /// A photo crop rather than a crisp redraw.
        let isCrop: Bool
    }

    private struct RenderKey: Equatable {
        let width: Int
        let scale: CGFloat
    }

    var body: some View {
        VStack(spacing: 20) {
            Spacer(minLength: 0)
            barcode
            Text(verbatim: code.payload)
                .font(.title3.monospaced())
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
                .accessibilityLabel(Text("Barcode number \(code.payload)"))
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: RenderKey(width: Int(width.rounded()), scale: displayScale)) {
            guard width > 0 else { return }
            let result = await Self.prepare(code, pageURL: pageURL, targetPixelWidth: width * displayScale)
            prepared = result.map { Prepared(image: $0.image, isCrop: $0.isCrop) }
            didFail = result == nil
        }
    }

    @ViewBuilder
    private var barcode: some View {
        if let prepared {
            if prepared.isCrop {
                Image(prepared.image, scale: displayScale, label: Text("Photo of the barcode on the receipt"))
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                // Shown at exactly its pixel size when it fits, so every module stays sharp.
                Image(prepared.image, scale: displayScale, label: Text("Barcode"))
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
                    .frame(
                        maxWidth: CGFloat(prepared.image.width) / displayScale,
                        maxHeight: CGFloat(prepared.image.height) / displayScale)
            }
        } else if didFail {
            ContentUnavailableView("Barcode Unavailable", systemImage: "barcode",
                                   description: Text("Show the cashier the number below."))
        } else {
            ProgressView()
                .accessibilityLabel("Loading barcode")
        }
    }

    @concurrent
    private static func prepare(
        _ code: DetectedBarcode, pageURL: URL?, targetPixelWidth: CGFloat
    ) async -> (image: CGImage, isCrop: Bool)? {
        if let natural = Barcodes.render(code, scale: 1) {
            let scale = BarcodeGeometry.wholeNumberScale(
                targetWidth: targetPixelWidth, naturalWidth: CGFloat(natural.width))
            if let image = scale == 1 ? natural : Barcodes.render(code, scale: scale) {
                return (image, false)
            }
        }
        guard let pageURL,
              let page = await ReceiptImageLoading.load(pageURL),
              let rect = BarcodeGeometry.cropRect(
                normalized: code.boundingBox, imageWidth: page.width, imageHeight: page.height),
              let crop = page.cropping(to: rect)
        else { return nil }
        return (crop, true)
    }
}
