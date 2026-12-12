import Foundation
import SwiftData

/// Run only on a disposable copy of the store, never on the phone or backup.
@main
struct MigrationCloneCheck {
    @MainActor static func main() throws {
        guard CommandLine.arguments.count == 2,
              CommandLine.arguments[1].contains("calorie-sync-migration-") else {
            fatalError("Expected a migration-test clone path")
        }
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let schema = Schema([FoodEntry.self, UserGoal.self, WeightEntry.self, UserSettings.self, ChatMessage.self, FoodPreference.self])
        let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = ModelContext(container)
        let foodCount = try context.fetchCount(FetchDescriptor<FoodEntry>())
        let habitCount = try context.fetchCount(FetchDescriptor<FoodPreference>())
        let records = try SyncModelAdapter.snapshot(context: context, baseline: [:])
        let scratchSchema = Schema([FoodEntry.self, FoodPreference.self])
        let scratch = try ModelContainer(for: scratchSchema, configurations: [ModelConfiguration(schema: scratchSchema, isStoredInMemoryOnly: true)])
        let scratchContext = ModelContext(scratch)
        try SyncModelAdapter.apply(records: records, context: scratchContext)
        let roundTrip = try SyncModelAdapter.snapshot(context: scratchContext, baseline: records)
        guard records == roundTrip else { fatalError("Record round trip mismatch") }
        var document = SyncDocument()
        document.records = records
        let encoded = try JSONEncoder().encode(document)
        guard encoded.count + 28 <= 8_000_000 else { fatalError("Sync document exceeds safe size limit") }
        print("Migration clone: \(foodCount) food records, \(habitCount) habits, \(encoded.count) encoded bytes")
    }
}
