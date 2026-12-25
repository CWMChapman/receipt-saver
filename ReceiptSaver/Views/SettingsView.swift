import SwiftUI
import UniformTypeIdentifiers
import ReceiptArchive
import ReceiptCore
import ReceiptGlance
#if os(macOS)
import AppKit
#endif

/// App settings: default collection and currency, reminder lead time, tags, export and import.
/// The Mac shows it in the Settings window (⌘,); iPhone and iPad in `SettingsSheet`.
/// Errors are shown here rather than through `AppModel.lastError`, because on the Mac the
/// main window's alert only appears while that window is key.
struct SettingsView: View {
    @Environment(AppModel.self) private var app

    @AppStorage(AppModel.defaultCollectionKey) private var defaultCollection = CollectionID.personal.rawValue
    @AppStorage(AppModel.defaultCurrencyKey) private var defaultCurrency = AppModel.regionCurrency
    @AppStorage(AppModel.reminderLeadDaysKey) private var leadDays = AppModel.defaultReminderLeadDays

    // Tags
    @State private var newTagName = ""
    @State private var newTagProblem: String?
    @State private var tagBeingRenamed: TagPreference?
    @State private var renameText = ""
    @State private var tagDeletion: TagDeletion?

    // Data
    @State private var folderAction: FolderAction?
    @State private var isPickingFolder = false
    @State private var runningAction: FolderAction?
    @State private var exportedFolder: URL?
    @State private var importSummary: ImportSummary?

    // One year
    @State private var years: [Int] = []
    @State private var year = 0
    @State private var yearTag: String?
    @State private var yearResult: YearExportResult?

    /// Shared files that couldn't be added.
    @State private var keptFiles: [URL] = []
    @State private var fileToDelete: URL?

    @State private var errorMessage: String?

    private struct TagDeletion: Identifiable {
        var name: String
        var receiptCount: Int
        var id: String { name }
    }

    private enum FolderAction {
        case export, `import`, year
    }

    var body: some View {
        Form {
            collectionSection
            currencySection
            remindersSection
            tagsSection
            dataSection
            if !years.isEmpty { yearSection }
            if !keptFiles.isEmpty { keptFilesSection }
        }
        .task {
            keptFiles = GlanceStorage.inbox?.setAsideFiles() ?? []
            await loadYears()
        }
        .formStyle(.grouped)
        .onChange(of: leadDays) { app.reminderLeadDaysChanged() }
        .fileImporter(isPresented: $isPickingFolder, allowedContentTypes: [.folder]) { result in
            guard let action = folderAction else { return }
            folderAction = nil
            switch result {
            case .success(let url):
                Task { await run(action, with: url) }
            case .failure:
                errorMessage = String(localized: "The folder couldn't be opened.")
            }
        }
        .alert("Rename Tag", isPresented: isPresent($tagBeingRenamed), presenting: tagBeingRenamed) { tag in
            TextField("Name", text: $renameText)
                .accessibilityLabel("New tag name")
            Button("Rename") {
                Task { await rename(tag) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { tag in
            Text("Every receipt tagged “\(tag.name)” will use the new name.")
        }
        .confirmationDialog(
            deletionTitle, isPresented: isPresent($tagDeletion), titleVisibility: .visible,
            presenting: tagDeletion
        ) { deletion in
            Button("Delete Tag", role: .destructive) {
                Task { await delete(deletion.name) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { deletion in
            if deletion.receiptCount == 0 {
                Text("No receipts have this tag.")
            } else {
                Text("It will be removed from ^[\(deletion.receiptCount) receipt](inflect: true). The receipts themselves are kept.")
            }
        }
        .alert("Import Complete", isPresented: isPresent($importSummary), presenting: importSummary) { _ in
            Button("OK", role: .cancel) {}
        } message: { summary in
            Text(verbatim: Self.importMessage(summary))
        }
        .alert("Something Went Wrong", isPresented: isPresent($errorMessage), presenting: errorMessage) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message)
        }
    }

    /// The counts, plus lines for restored images and failures only when there were any.
    private static func importMessage(_ summary: ImportSummary) -> String {
        var message = String(localized: "Added: \(summary.added)\nUpdated: \(summary.updated)\nAlready up to date: \(summary.skipped)")
        if summary.repaired > 0 {
            message += "\n" + String(localized: "Missing images restored: \(summary.repaired)")
        }
        if summary.failed > 0 {
            message += "\n" + String(localized: "Couldn't import: \(summary.failed). Check that the folder is fully downloaded, then import it again.")
        }
        return message
    }

    // MARK: - Sections

    private var collectionSection: some View {
        Section {
            // Only Mine in phase 1; Family is reserved.
            Picker("New Receipts Go To", selection: $defaultCollection) {
                Text("Mine").tag(CollectionID.personal.rawValue)
            }
            .accessibilityLabel("Default collection")
        } header: {
            Text("Default Collection")
        } footer: {
            Text("Mine is the only collection for now.")
        }
    }

    private var currencySection: some View {
        Section {
            CurrencyPicker("Currency", selection: $defaultCurrency)
                .accessibilityLabel("Default currency")
        } header: {
            Text("Default Currency")
        } footer: {
            Text("For new receipts where no currency can be read. You can change it on each receipt.")
        }
    }

    private var remindersSection: some View {
        Section {
            Stepper(value: $leadDays, in: 0...14) {
                LabeledContent("Remind Me") {
                    Text(leadDaysDescription)
                }
            }
            .accessibilityLabel("Reminder lead time")
            .accessibilityValue(Text(leadDaysDescription))
        } header: {
            Text("Reminders")
        } footer: {
            Text("Reminders come at 9 AM. There's always one on the return-by day itself.")
        }
    }

    private var leadDaysDescription: AttributedString {
        leadDays == 0
            ? AttributedString(localized: "Only on the day")
            : AttributedString(localized: "^[\(leadDays) day](inflect: true) before")
    }

    private var tagsSection: some View {
        Section {
            ForEach(app.tags.tags, id: \.name) { tag in
                tagRow(tag)
            }
            HStack {
                TextField("New Tag", text: $newTagName)
                    .accessibilityLabel("New tag name")
                    .onSubmit(addTag)
                    .onChange(of: newTagName) { newTagProblem = nil }
                Button("Add", action: addTag)
                    .buttonStyle(.borderless)
                    .disabled(newTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Add tag")
            }
            if let newTagProblem {
                Text(newTagProblem)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Tags")
        } footer: {
            Text("Renaming or deleting a tag changes it on every receipt.")
        }
    }

    private func tagRow(_ tag: TagPreference) -> some View {
        HStack {
            Label {
                Text(verbatim: tag.name)
            } icon: {
                Image(systemName: "tag")
                    .foregroundStyle(Color(tagColorName: tag.colorName))
            }
            .accessibilityLabel(Text("Tag \(tag.name)"))
            Spacer()
            Button {
                renameText = tag.name
                tagBeingRenamed = tag
            } label: {
                Label("Rename", systemImage: "pencil")
                    .labelStyle(.iconOnly)
            }
            .accessibilityLabel(Text("Rename \(tag.name)"))
            Button(role: .destructive) {
                Task { await requestDelete(tag.name) }
            } label: {
                Label("Delete", systemImage: "trash")
                    .labelStyle(.iconOnly)
            }
            .accessibilityLabel(Text("Delete \(tag.name)"))
        }
        // Borderless, so tapping the row on iOS doesn't trigger both buttons.
        .buttonStyle(.borderless)
    }

    private var dataSection: some View {
        Section {
            Button {
                pickFolder(for: .export)
            } label: {
                Label("Export All Receipts…", systemImage: "square.and.arrow.up")
            }
            .accessibilityLabel("Export all receipts")
            Button {
                pickFolder(for: .import)
            } label: {
                Label("Import Receipts…", systemImage: "square.and.arrow.down")
            }
            .accessibilityLabel("Import receipts")
            if let runningAction {
                HStack {
                    ProgressView()
                    Text(runningAction == .import ? "Importing…" : "Exporting…")
                }
                .accessibilityElement(children: .combine)
            } else if let exportedFolder {
                exportResult(exportedFolder)
            }
        } header: {
            Text("Data")
        } footer: {
            Text("Export saves every receipt, its images and a spreadsheet in a new folder inside the folder you choose, such as one in iCloud Drive. Import reads such a folder back; a receipt you already have is replaced only by a newer copy.")
        }
        .disabled(runningAction != nil)
    }

    private var yearSection: some View {
        Section {
            Picker("Year", selection: $year) {
                ForEach(years, id: \.self) { Text(verbatim: String($0)).tag($0) }
            }
            Picker("Tag", selection: $yearTag) {
                Text("All Receipts").tag(String?.none)
                ForEach(app.tags.tags, id: \.name) { Text(verbatim: $0.name).tag(Optional($0.name)) }
            }
            Button {
                pickFolder(for: .year)
            } label: {
                Label("Export This Year…", systemImage: "calendar")
            }
            if let yearResult {
                VStack(alignment: .leading, spacing: 6) {
                    exportResult(yearResult.folder)
                    Text(verbatim: Self.yearMessage(yearResult))
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("One Year, for Taxes or an HSA")
        } footer: {
            Text("Saves a PDF of each receipt and a spreadsheet with totals. It isn't a backup: use Export All Receipts for that.")
        }
        .disabled(runningAction != nil)
        .onChange(of: year) { yearResult = nil }
        .onChange(of: yearTag) { yearResult = nil }
    }

    /// What was exported, and what the user should know is missing from it.
    private static func yearMessage(_ result: YearExportResult) -> String {
        var lines = [String(inflecting: AttributedString(localized: "^[\(result.receipts) receipt](inflect: true) exported."))]
        if result.returned > 0 {
            lines.append(String(localized: "Returned, so not in the totals: \(result.returned)"))
        }
        if result.undated > 0 {
            lines.append(String(localized: "Left out because they have no purchase date: \(result.undated)"))
        }
        if result.withoutTotal > 0 {
            lines.append(String(localized: "Listed without a total: \(result.withoutTotal)"))
        }
        if result.missingImages > 0 {
            lines.append(String(localized: "Listed without a PDF because an image is missing: \(result.missingImages)"))
        }
        return lines.joined(separator: "\n")
    }

    private var keptFilesSection: some View {
        Section {
            ForEach(keptFiles, id: \.self) { file in
                HStack {
                    ShareLink(item: file) {
                        Label {
                            Text("Shared \((SharedInbox.dateShared(file) ?? .now).formatted(date: .abbreviated, time: .shortened))")
                        } icon: {
                            Image(systemName: "doc.badge.ellipsis")
                        }
                    }
                    Spacer()
                    Button("Try Again") {
                        try? GlanceStorage.inbox?.putBack(file)
                        keptFiles.removeAll { $0 == file }
                        Task {
                            await app.importSharedFiles()
                            keptFiles = GlanceStorage.inbox?.setAsideFiles() ?? []
                        }
                    }
                    Button(role: .destructive) {
                        fileToDelete = file
                    } label: {
                        Label("Delete", systemImage: "trash")
                            .labelStyle(.iconOnly)
                    }
                    .confirmationDialog(
                        "Delete this file?",
                        isPresented: Binding { fileToDelete == file } set: { if !$0 { fileToDelete = nil } },
                        titleVisibility: .visible
                    ) {
                        Button("Delete", role: .destructive) {
                            try? GlanceStorage.inbox?.remove(file)
                            keptFiles.removeAll { $0 == file }
                        }
                    } message: {
                        Text("It may be the only copy.")
                    }
                }
                .buttonStyle(.borderless)
            }
        } header: {
            Text("Shared Files That Couldn't Be Added")
        } footer: {
            Text("Tap a file to save or open it somewhere else. A PDF with a password can't be added.")
        }
    }

    private func loadYears() async {
        years = await app.exportableYears()
        if !years.contains(year) { year = years.first ?? 0 }
    }

    private func exportResult(_ folder: URL) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Exported to “\(folder.lastPathComponent)”.")
            #if os(macOS)
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([folder])
            }
            .accessibilityLabel("Show the export in Finder")
            #endif
        }
    }

    private var deletionTitle: Text {
        if let tagDeletion {
            Text("Delete the tag “\(tagDeletion.name)”?")
        } else {
            Text("Delete Tag")
        }
    }

    // MARK: - Actions

    private func addTag() {
        let name = newTagName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let problem = app.tagNameProblem(name) {
            newTagProblem = problem
            return
        }
        let colors = TagChipsView.newTagColors
        app.tags.add(TagPreference(name: name, colorName: colors[app.tags.tags.count % colors.count]))
        newTagName = ""
        newTagProblem = nil
    }

    private func rename(_ tag: TagPreference) async {
        if let problem = app.tagNameProblem(renameText, renaming: tag.name) {
            errorMessage = problem
            return
        }
        do {
            try await app.renameTag(tag.name, to: renameText)
        } catch {
            errorMessage = String(localized: "The tag couldn't be renamed.")
        }
    }

    private func requestDelete(_ name: String) async {
        do {
            tagDeletion = TagDeletion(name: name, receiptCount: try await app.receiptCount(taggedWith: name))
        } catch {
            errorMessage = String(localized: "The tag couldn't be deleted.")
        }
    }

    private func delete(_ name: String) async {
        do {
            try await app.removeTag(name)
        } catch {
            errorMessage = String(localized: "The tag couldn't be deleted.")
        }
    }

    private func pickFolder(for action: FolderAction) {
        folderAction = action
        isPickingFolder = true
    }

    private func run(_ action: FolderAction, with folder: URL) async {
        runningAction = action
        exportedFolder = nil
        defer { runningAction = nil }
        switch action {
        case .export:
            do {
                exportedFolder = try await app.exportAll(to: folder)
            } catch {
                errorMessage = String(localized: "The receipts couldn't be exported.")
            }
        case .year:
            yearResult = nil
            // The tag may have been renamed or deleted since it was chosen.
            guard yearTag == nil || app.tags.tags.contains(where: { $0.name == yearTag }) else {
                yearTag = nil
                errorMessage = String(localized: "That tag no longer exists. Choose another.")
                return
            }
            do {
                yearResult = try await app.exportYear(year, tag: yearTag, to: folder)
            } catch {
                errorMessage = String(localized: "The receipts couldn't be exported.")
            }
        case .import:
            do {
                importSummary = try await app.importArchive(at: folder)
                await loadYears()
            } catch let error as ArchiveError {
                errorMessage = Self.message(for: error)
            } catch {
                errorMessage = String(localized: "The receipts couldn't be imported.")
            }
        }
    }

    private static func message(for error: ArchiveError) -> String {
        switch error {
        case .missingManifest:
            String(localized: "That folder isn't a Receipt Saver export. Choose the folder named “ReceiptSaver Export” followed by a date.")
        case .unsupportedVersion:
            String(localized: "That export was made by a newer version of Receipt Saver. Update the app, then try again.")
        case .unreadableManifest, .invalidFileName:
            // invalidFileName is counted per receipt in the summary; listed for completeness.
            String(localized: "The export couldn't be read. It may be damaged or incomplete.")
        }
    }

    /// A Bool binding that is true while `value` is set and clears it when set to false.
    private func isPresent<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}

#if os(iOS)
/// Settings as a sheet from the sidebar toolbar on iPhone and iPad.
struct SettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SettingsView()
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}
#endif
