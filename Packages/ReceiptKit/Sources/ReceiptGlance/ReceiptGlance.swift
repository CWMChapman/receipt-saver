import Foundation

/// Where the app and its extensions share data.
public enum GlanceStorage {
    public static let appGroup = "group.dev.cwmchapman.ReceiptSaver"

    /// The Return Soon widget's kind: the app reloads the widget by this name.
    public static let returnSoonKind = "dev.cwmchapman.ReceiptSaver.ReturnSoon"

    /// Nil when this build isn't allowed to use the App Group.
    public static var snapshotURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("UpcomingReturns.json")
    }

    /// Nil in the same case.
    public static var inbox: SharedInbox? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
            .map { SharedInbox(folder: $0.appendingPathComponent("Inbox", isDirectory: true)) }
    }
}

/// Links from the widget to a receipt: `receiptsaver://receipt/<id>`.
public enum ReceiptLink {
    public static func url(for id: UUID) -> URL {
        URL(string: "receiptsaver://receipt/\(id.uuidString)")!
    }

    /// Nil for anything that isn't exactly such a link.
    public static func receiptID(from url: URL) -> UUID? {
        guard url.scheme == "receiptsaver", url.host() == "receipt" else { return nil }
        return UUID(uuidString: String(url.path().dropFirst()))
    }
}
