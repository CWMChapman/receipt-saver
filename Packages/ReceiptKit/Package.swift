// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ReceiptKit",
    defaultLocalization: "en",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [
        .library(name: "ReceiptGlance", targets: ["ReceiptGlance"]),
        .library(name: "ReceiptCore", targets: ["ReceiptCore"]),
        .library(name: "ReceiptProcessing", targets: ["ReceiptProcessing"]),
        .library(name: "ReceiptReminders", targets: ["ReceiptReminders"]),
        .library(name: "ReceiptArchive", targets: ["ReceiptArchive"]),
    ],
    targets: [
        .target(name: "ReceiptGlance"),
        .testTarget(name: "ReceiptGlanceTests", dependencies: ["ReceiptGlance"]),
        .target(name: "ReceiptCore", dependencies: ["ReceiptGlance"]),
        .testTarget(name: "ReceiptCoreTests", dependencies: ["ReceiptCore", "ReceiptGlance"]),
        .target(name: "ReceiptProcessing", dependencies: ["ReceiptCore"]),
        .testTarget(
            name: "ReceiptProcessingTests",
            dependencies: ["ReceiptProcessing", "ReceiptCore"],
            resources: [.copy("Fixtures")]
        ),
        .target(name: "ReceiptReminders", dependencies: ["ReceiptCore"], resources: [.process("Resources")]),
        .testTarget(name: "ReceiptRemindersTests", dependencies: ["ReceiptReminders", "ReceiptCore"]),
        .target(name: "ReceiptArchive", dependencies: ["ReceiptCore"]),
        .testTarget(name: "ReceiptArchiveTests", dependencies: ["ReceiptArchive", "ReceiptCore"]),
    ],
    swiftLanguageModes: [.v6]
)
