import SwiftData

public enum ReceiptMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] { [SchemaV1.self] }
    public static var stages: [MigrationStage] { [] }
}

public func makeModelContainer(inMemory: Bool) throws -> ModelContainer {
    let schema = Schema(versionedSchema: SchemaV1.self)
    let configuration = ModelConfiguration(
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
