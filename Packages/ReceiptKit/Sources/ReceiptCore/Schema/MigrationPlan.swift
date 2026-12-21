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
        cloudKitDatabase: .none
    )
    return try ModelContainer(
        for: schema,
        migrationPlan: ReceiptMigrationPlan.self,
        configurations: [configuration]
    )
}
