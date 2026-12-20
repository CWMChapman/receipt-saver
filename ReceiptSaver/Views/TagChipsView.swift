import SwiftUI
import ReceiptCore

/// The receipt's tags as removable chips, plus an add menu listing library tags not yet
/// applied and "New Tag…". Reports the new tag list through `onChange`; the caller saves it
/// through `ReceiptStore.setTags`.
struct TagChipsView: View {
    let tagNames: [String]
    let onChange: ([String]) -> Void

    @Environment(AppModel.self) private var app
    @State private var isNamingNewTag = false
    @State private var newTagName = ""

    /// Colors handed to new tags in turn (also used by Settings).
    static let newTagColors = ["purple", "teal", "pink", "indigo", "red", "mint", "yellow", "brown"]

    private var availableTags: [TagPreference] {
        app.tags.tags.filter { tag in
            !tagNames.contains { $0.caseInsensitiveCompare(tag.name) == .orderedSame }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tags")
                .font(.headline)
            FlowLayout(spacing: 8) {
                ForEach(tagNames, id: \.self) { name in
                    chip(name)
                }
                addMenu
            }
        }
        .alert("New Tag", isPresented: $isNamingNewTag) {
            TextField("Tag Name", text: $newTagName)
                .accessibilityLabel("Tag Name")
            Button("Add") { addNewTag() }
            Button("Cancel", role: .cancel) { newTagName = "" }
        } message: {
            Text("The tag is added to this receipt and to your tag list.")
        }
    }

    private func chip(_ name: String) -> some View {
        Button {
            onChange(tagNames.filter { $0 != name })
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: name)
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(color(for: name).opacity(0.2), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Remove tag \(name)"))
    }

    private var addMenu: some View {
        Menu {
            ForEach(availableTags, id: \.name) { tag in
                Button {
                    onChange(tagNames + [tag.name])
                } label: {
                    Text(verbatim: tag.name)
                }
            }
            if !availableTags.isEmpty { Divider() }
            Button("New Tag…") {
                newTagName = ""
                isNamingNewTag = true
            }
        } label: {
            Label("Add Tag", systemImage: "plus")
                .font(.subheadline)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.quaternary, in: .capsule)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Add Tag")
    }

    private func color(for name: String) -> Color {
        let tag = app.tags.tags.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        return Color(tagColorName: tag?.colorName ?? "gray")
    }

    private func addNewTag() {
        let name = newTagName.trimmingCharacters(in: .whitespacesAndNewlines)
        newTagName = ""
        guard !name.isEmpty else { return }
        let colorName = Self.newTagColors[app.tags.tags.count % Self.newTagColors.count]
        app.tags.add(TagPreference(name: name, colorName: colorName))
        // Use the library's spelling if the tag already existed under different case.
        let canonical = app.tags.tags.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.name ?? name
        guard !tagNames.contains(where: { $0.caseInsensitiveCompare(canonical) == .orderedSame }) else { return }
        onChange(tagNames + [canonical])
    }
}

/// Lays children out left to right, wrapping onto new lines, so chips reflow with
/// Dynamic Type and window width.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, maxWidth: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, maxWidth: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let fitted = measure(subviews[index], maxWidth: bounds.width)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - fitted.height) / 2),
                    proposal: ProposedViewSize(fitted))
                x += fitted.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    /// The ideal size, or for a child wider than a row (a long tag name at a large text
    /// size) its size at the row width, so its text wraps rather than being cut off.
    private func measure(_ subview: LayoutSubview, maxWidth: CGFloat) -> CGSize {
        let ideal = subview.sizeThatFits(.unspecified)
        guard ideal.width > maxWidth else { return ideal }
        let wrapped = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
        return CGSize(width: min(wrapped.width, maxWidth), height: wrapped.height)
    }

    private func arrange(_ subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = measure(subviews[index], maxWidth: maxWidth)
            let width = size.width
            if !row.indices.isEmpty, row.width + spacing + width > maxWidth {
                rows.append(row)
                row = Row()
            }
            row.width += (row.indices.isEmpty ? 0 : spacing) + width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}
