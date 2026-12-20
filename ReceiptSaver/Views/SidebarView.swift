import SwiftUI
import ReceiptCore

/// What the sidebar can select. Selecting one writes collection / tag / returnableOnly
/// into the window's `filter`. Family stays hidden in phase 1.
enum SidebarItem: Hashable {
    case all
    case mine
    case returnSoon
    case tag(String)

    init(filter: ReceiptFilter) {
        if filter.returnableOnly {
            self = .returnSoon
        } else if let tag = filter.tag {
            self = .tag(tag)
        } else if filter.collection == .personal {
            self = .mine
        } else {
            self = .all
        }
    }

    /// Sets collection / tag / returnableOnly; keeps the search text.
    func apply(to filter: inout ReceiptFilter) {
        filter.collection = self == .mine ? .personal : nil
        filter.returnableOnly = self == .returnSoon
        if case .tag(let name) = self {
            filter.tag = name
        } else {
            filter.tag = nil
        }
    }

    var title: Text {
        switch self {
        case .all: Text("All")
        case .mine: Text("Mine")
        case .returnSoon: Text("Return soon")
        case .tag(let name): Text(verbatim: name)
        }
    }
}

struct SidebarView: View {
    @Environment(AppModel.self) private var app
    @Environment(WindowState.self) private var window
    #if os(iOS)
    @State private var isSettingsPresented = false
    #endif

    var body: some View {
        // Stored, not derived from the filter: on compact widths, going back to the
        // sidebar sets it to nil, and a derived value would re-select at once.
        @Bindable var window = window
        List(selection: $window.sidebarSelection) {
            Section {
                Label("All", systemImage: "tray.full")
                    .tag(SidebarItem.all)
                Label("Mine", systemImage: "person")
                    .tag(SidebarItem.mine)
                Label("Return soon", systemImage: "clock.arrow.circlepath")
                    .tag(SidebarItem.returnSoon)
            }
            if !app.tags.tags.isEmpty {
                Section("Tags") {
                    ForEach(app.tags.tags, id: \.name) { tag in
                        Label {
                            Text(verbatim: tag.name)
                        } icon: {
                            Image(systemName: "tag")
                                .foregroundStyle(Color(tagColorName: tag.colorName))
                        }
                        .accessibilityLabel(Text("Tag \(tag.name)"))
                        .tag(SidebarItem.tag(tag.name))
                    }
                }
            }
        }
        .navigationTitle("Receipt Saver")
        #if os(iOS)
        // The Mac has the Settings window (⌘,) instead.
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    isSettingsPresented = true
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                .accessibilityLabel("Settings")
            }
        }
        .sheet(isPresented: $isSettingsPresented) {
            SettingsSheet()
        }
        #endif
    }
}

extension Color {
    /// Maps a `TagPreference.colorName` to a system color.
    init(tagColorName name: String) {
        switch name {
        case "red": self = .red
        case "orange": self = .orange
        case "yellow": self = .yellow
        case "green": self = .green
        case "mint": self = .mint
        case "teal": self = .teal
        case "cyan": self = .cyan
        case "blue": self = .blue
        case "indigo": self = .indigo
        case "purple": self = .purple
        case "pink": self = .pink
        case "brown": self = .brown
        default: self = .gray
        }
    }
}
