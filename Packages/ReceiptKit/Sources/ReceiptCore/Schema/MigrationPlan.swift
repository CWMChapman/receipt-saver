import Foundation
import SwiftData

public enum ReceiptMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] { [SchemaV1.self, SchemaV2.self] }
    public static var stages: [MigrationStage] {
        [.lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self)]
    }
}

public func makeModelContainer(inMemory: Bool) throws -> ModelContainer {
    try makeModelContainer(inMemory: inMemory, url: nil)
}

/// `url` is for tests; nil is the app's own database.
func makeModelContainer(inMemory: Bool, url: URL?) throws -> ModelContainer {
    let schema = Schema(versionedSchema: SchemaV2.self)
    let configuration = url.map {
        ModelConfiguration(schema: schema, url: $0, cloudKitDatabase: .none)
    } ?? ModelConfiguration(
        schema: schema,
        isStoredInMemoryOnly: inMemory,
        // The default would copy the store into the App Group the app shares with its widget,
        // and use the copy from then on. It stays with the app.
        groupContainer: .none,
        cloudKitDatabase: .none
    )
    return try ModelContainer(
        for: schema,
        migrationPlan: ReceiptMigrationPlan.self,
        configurations: [configuration]
    )
}
