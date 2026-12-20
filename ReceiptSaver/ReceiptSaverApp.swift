import SwiftUI
import ReceiptCore
import ReceiptProcessing
import ReceiptReminders
import ReceiptArchive

/// Placeholder entry point that proves the app links all four ReceiptKit
/// modules. Task 13 replaces it with the real app wiring.
@main
struct ReceiptSaverApp: App {
    var body: some Scene {
        WindowGroup {
            Text("Receipt Saver")
                .font(.title)
                .padding()
        }
    }
}
