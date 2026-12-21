import SwiftUI
import CoreGraphics
import ImageIO
import ReceiptCore

struct ReceiptRow: View {
    let receipt: Receipt
    let thumbnailURL: URL
    var now: Date = .now
    /// Being read for the first time: shows "Reading…" with a spinner instead of empty fields.
    var isReading = false

    @ScaledMetric(relativeTo: .body) private var thumbnailWidth: CGFloat = 44
    @ScaledMetric(relativeTo: .body) private var thumbnailHeight: CGFloat = 58
    @ScaledMetric(relativeTo: .caption) private var reviewDotSize: CGFloat = 7
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var thumbnail: CGImage?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            thumbnailView

            VStack(alignment: .leading, spacing: 4) {
                AdaptiveStack(verticalAlignment: .firstTextBaseline, spacing: 8) {
                    merchantText
                        .font(.headline)
                        // Long names wrap fully at the accessibility sizes.
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let total = receipt.total {
                        Text(total, format: .currency(code: receipt.currencyCode))
                            .font(.body.monospacedDigit())
                            .layoutPriority(1)
                    }
                }
                AdaptiveStack(verticalAlignment: .firstTextBaseline, spacing: 8) {
                    Text(displayDate, format: .dateTime.month(.abbreviated).day().year())
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let badge = returnBadge {
                        Text(badge)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.orange.opacity(0.2), in: .capsule)
                    }
                    if isReading {
                        HStack(spacing: 4) {
                            ProgressView()
                                .controlSize(.mini)
                            Text("Reading…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if receipt.needsReview {
                        HStack(spacing: 3) {
                            Image(systemName: "circle.fill")
                                .font(.system(size: reviewDotSize))
                                .foregroundStyle(.blue)
                            Text("Review")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(spokenSummary))
        .task(id: thumbnailURL) {
            thumbnail = await Self.loadThumbnail(at: thumbnailURL)
        }
    }

    private var thumbnailView: some View {
        Group {
            if let thumbnail {
                Image(decorative: thumbnail, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "doc.text")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.quaternary)
            }
        }
        // An image size, not a layout constraint; it scales with Dynamic Type.
        .frame(width: thumbnailWidth, height: thumbnailHeight)
        .clipShape(.rect(cornerRadius: 6))
        .accessibilityHidden(true)
    }

    private var merchantText: Text {
        if let name = receipt.merchantName, !name.isEmpty {
            Text(verbatim: name)
        } else {
            Text("Receipt")
        }
    }

    private var displayDate: Date {
        receipt.purchaseDate ?? receipt.createdAt
    }

    /// "Return in N days" or "Last day", only while the return window is open.
    private var returnBadge: AttributedString? {
        guard ReturnWindow.isReturnSoon(receipt, now: now), let returnBy = receipt.returnByDate else {
            return nil
        }
        let calendar = Calendar.current
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: returnBy)).day ?? 0
        if days <= 0 {
            return AttributedString(localized: "Last day")
        }
        return AttributedString(localized: "Return in ^[\(days) day](inflect: true)")
    }

    private var spokenSummary: String {
        var parts: [String] = []
        if let name = receipt.merchantName, !name.isEmpty {
            parts.append(name)
        } else {
            parts.append(String(localized: "Receipt"))
        }
        if let total = receipt.total {
            parts.append(total.formatted(.currency(code: receipt.currencyCode)))
        }
        parts.append(displayDate.formatted(date: .long, time: .omitted))
        if let badge = returnBadge {
            parts.append(String(badge.characters))
        }
        if receipt.needsReview {
            parts.append(String(localized: "Needs review"))
        }
        // The locale's list separators ("A, B, C" in English) rather than a hard-coded comma.
        return parts.formatted(.list(type: .and, width: .narrow))
    }

    /// Decodes a small thumbnail off the main actor. Missing files give nil.
    @concurrent
    nonisolated private static func loadThumbnail(at url: URL) async -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 240,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
