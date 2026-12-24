import ReceiptGlance
import SwiftUI
import WidgetKit

struct ReturnSoonView: View {
    let entry: ReturnSoonEntry

    @Environment(\.widgetFamily) private var family

    private var returns: [UpcomingReturn] { entry.returns ?? [] }

    var body: some View {
        content
            .widgetURL(returns.first.map { ReceiptLink.url(for: $0.id) })
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        #if os(iOS)
        case .accessoryInline: inline
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        #endif
        case .systemMedium: fittingList(limits: [3, 2, 1], spacing: 8)
        case .systemLarge: fittingList(limits: [7, 6, 5, 4, 3, 2, 1], spacing: 16)
        default: small
        }
    }

    // MARK: - Home Screen and desktop

    private var header: some View {
        Label("Return Soon", systemImage: "arrow.uturn.backward")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.orange)
            .lineLimit(1)
            .widgetAccentable()
    }

    private var emptyMessage: some View {
        (entry.returns == nil ? Text("Open Receipt Saver to get started") : Text("No returns coming up"))
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            Spacer(minLength: 0)
            if let next = returns.first {
                storeName(next)
                    .font(.headline)
                    .lineLimit(2)
                daysLeft(next)
                    .font(.subheadline)
                if returns.count > 1 {
                    more(returns.count - 1)
                }
            } else {
                emptyMessage
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    /// As many rows as fit: fewer with larger text or on a smaller screen.
    private func fittingList(limits: [Int], spacing: CGFloat) -> some View {
        ViewThatFits(in: .vertical) {
            ForEach(limits, id: \.self) { list(limit: $0, spacing: spacing) }
        }
    }

    private func list(limit: Int, spacing: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            HStack {
                header
                Spacer()
                if returns.count > limit { more(returns.count - limit) }
            }
            if returns.isEmpty {
                emptyMessage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ForEach(returns.prefix(limit)) { item in
                    Link(destination: ReceiptLink.url(for: item.id)) { row(item) }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ item: UpcomingReturn) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            storeName(item)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(item.returnBy, format: .dateTime.month(.abbreviated).day())
                .font(.caption)
                .foregroundStyle(.secondary)
            daysLeft(item)
                .font(.caption.weight(.medium))
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Lock Screen

    #if os(iOS)
    @ViewBuilder
    private var inline: some View {
        if let next = returns.first {
            // One line of plain text, so the name can't be hidden by itself.
            Label {
                Text("\(storeText(next)): \(daysText(next))")
            } icon: {
                Image(systemName: "arrow.uturn.backward")
            }
            .privacySensitive()
        } else {
            Text("No returns coming up")
        }
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.caption2)
                if let next = returns.first {
                    (days(next) <= 0 ? Text("Today") : Text("^[\(days(next)) day](inflect: true)"))
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(.horizontal, 4)
                } else {
                    Text(verbatim: "–")
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(returns.first.map { Text("Next return: \(daysText($0))") } ?? Text("No returns coming up"))
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            Label("Return Soon", systemImage: "arrow.uturn.backward")
                .font(.caption2)
                .widgetAccentable()
            if let next = returns.first {
                storeName(next)
                    .font(.headline)
                    .lineLimit(1)
                daysLeft(next)
                    .font(.caption)
            } else {
                emptyMessage
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    #endif

    // MARK: - Pieces

    private func storeText(_ item: UpcomingReturn) -> String {
        item.store ?? String(localized: "Receipt")
    }

    private func storeName(_ item: UpcomingReturn) -> some View {
        Text(verbatim: storeText(item))
            .privacySensitive()
    }

    private func days(_ item: UpcomingReturn) -> Int {
        item.daysLeft(on: entry.date, calendar: .current)
    }

    private func daysText(_ item: UpcomingReturn) -> String {
        let days = days(item)
        if days <= 0 { return String(localized: "Last day") }
        return String(AttributedString(localized: "^[\(days) day](inflect: true) left").characters)
    }

    /// Orange in the last three days.
    private func daysLeft(_ item: UpcomingReturn) -> some View {
        Text(verbatim: daysText(item))
            .foregroundStyle(days(item) <= 3 ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
    }

    private func more(_ count: Int) -> some View {
        Text("+\(count) more")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}
