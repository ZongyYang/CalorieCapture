import Foundation
import SwiftData

final class FakeSyncTransport: SyncTransport {
    var document = SyncDocument()
    var revision = 0
    var writes = 0
    func read() async throws -> (document: SyncDocument, sha: String?) { (document, revision == 0 ? nil : String(revision)) }
    func write(_ next: SyncDocument, sha: String?) async throws -> String {
        guard sha == (revision == 0 ? nil : String(revision)) else { throw GitHubSyncTransportError.revisionConflict }
        document = next; revision += 1; writes += 1
        return String(revision)
    }
}

@main
struct GitHubSyncCoordinatorTests {
    @MainActor static func main() async throws {
        let schema = Schema([FoodEntry.self, FoodPreference.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context = container.mainContext
        let entry = FoodEntry(rawInput: "example", foodName: "Example", grams: 100, calories: 120, protein: 4, carbohydrates: 5, fat: 6)
        context.insert(entry); try context.save()
        let transport = FakeSyncTransport()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("calorie-sync-" + UUID().uuidString)
        let first = try await GitHubSyncCoordinator.synchronize(container: container, transport: transport, directory: dir)
        precondition(first == 1 && transport.writes == 1)
        let backupFiles = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        precondition(backupFiles.contains(where: { $0.hasPrefix("backup-") }))

        let remoteID = UUID().uuidString.lowercased()
        let remote = SyncFoodRecord(id: remoteID, rawInput: "web", foodName: "Web item", brand: nil, grams: 100,
            calories: 20, protein: 1, carbohydrates: 2, fat: 0, createdAt: 1000,
            categoryRawValue: "正餐", mealTypeRawValue: "午餐", energyUnitRawValue: "kilocalorie", nutritionEstimatedByAI: false)
        transport.document.records["food:" + remoteID] = try SyncRecordCodec.encode(remote)
        transport.revision += 1
        let second = try await GitHubSyncCoordinator.synchronize(container: container, transport: transport, directory: dir)
        precondition(second == 2 && transport.writes == 1)
        let loaded = try ModelContext(container).fetch(FetchDescriptor<FoodEntry>())
        precondition(loaded.count == 2)
        precondition(loaded.first(where: { $0.id.uuidString.lowercased() == remoteID })?.suppressHealthKitExport == true)

        let updateContext = ModelContext(container)
        let changed = try updateContext.fetch(FetchDescriptor<FoodEntry>()).first(where: { $0.id == entry.id })!
        changed.calories = 130; try updateContext.save()
        let originalKey = "food:" + entry.id.uuidString.lowercased()
        let duplicateTransport = FakeSyncTransport()
        var duplicate = try SyncRecordCodec.decode(SyncFoodRecord.self, from: transport.document.records[originalKey]!)
        duplicate.id = UUID().uuidString.lowercased()
        duplicateTransport.document.records["food:" + duplicate.id] = try SyncRecordCodec.encode(duplicate)
        let anotherDir = FileManager.default.temporaryDirectory.appendingPathComponent("calorie-sync-" + UUID().uuidString)
        // The local record is currently being edited below; check duplication
        // against a separate unchanged in-memory store.
        let secondContainer = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let duplicateContext = secondContainer.mainContext
        let original = FoodEntry(rawInput: duplicate.rawInput, foodName: duplicate.foodName, grams: duplicate.grams,
            calories: duplicate.calories, protein: duplicate.protein, carbohydrates: duplicate.carbohydrates, fat: duplicate.fat,
            date: Date(timeIntervalSince1970: duplicate.createdAt))
        original.id = entry.id
        duplicateContext.insert(original); try duplicateContext.save()
        do {
            _ = try await GitHubSyncCoordinator.synchronize(container: secondContainer, transport: duplicateTransport, directory: anotherDir)
            fatalError("potential initial duplicates must block sync")
        } catch GitHubSyncCoordinatorError.possibleDuplicates {}
        precondition(duplicateTransport.writes == 0)
        var other = try SyncRecordCodec.decode(SyncFoodRecord.self, from: transport.document.records[originalKey]!)
        other.calories = 140
        transport.document.records[originalKey] = try SyncRecordCodec.encode(other)
        transport.revision += 1
        do {
            _ = try await GitHubSyncCoordinator.synchronize(container: container, transport: transport, directory: dir)
            fatalError("concurrent edits must not be overwritten")
        } catch GitHubSyncCoordinatorError.conflicts(let rows) {
            precondition(rows.count == 1 && rows[0].id == originalKey)
            let choice = SyncChoice(dispute: rows[0], keepLocal: true)
            _ = try await GitHubSyncCoordinator.synchronize(container: container, transport: transport, directory: dir, choices: [originalKey: choice])
            let saved = try SyncRecordCodec.decode(SyncFoodRecord.self, from: transport.document.records[originalKey]!)
            precondition(saved.calories == 130)
        }
        precondition(transport.writes == 2)
        transport.revision = 0
        transport.document = SyncDocument()
        do {
            _ = try await GitHubSyncCoordinator.synchronize(container: container, transport: transport, directory: dir)
            fatalError("missing remote file must not clear data")
        } catch GitHubSyncTransportError.missingFile {}
        let final = try ModelContext(container).fetch(FetchDescriptor<FoodEntry>())
        precondition(final.first(where: { $0.id == entry.id })?.calories == 130)
        print("Sync coordinator tests passed")
    }
}
