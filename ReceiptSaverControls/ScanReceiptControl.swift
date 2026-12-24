import AppIntents
import SwiftUI
import WidgetKit

/// A button for Control Center, the Lock Screen and the Action button that opens the app and
/// starts a scan. It shares no data with the app; the intent runs there.
struct ScanReceiptControl: ControlWidget {
    static let kind = "dev.cwmchapman.ReceiptSaver.Controls.scan"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: ScanReceiptIntent()) {
                Label("Scan Receipt", systemImage: "doc.viewfinder")
            }
        }
        .displayName("Scan Receipt")
        .description("Opens Receipt Saver and starts scanning a receipt.")
    }
}
