import Foundation
import SwiftData

@main
struct SyncModelAdapterTests {
    @MainActor static func main() throws {
        let schema = Schema([FoodEntry.self, FoodPreference.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext
        let food = FoodEntry(rawInput: "test", foodName: "Example", grams: 100, calories: 50, protein: 2, carbohydrates: 3, fat: 4)
        let habit = FoodPreference(keyword: "Example", grams: 100, calories: 50, protein: 2, carbs: 3, fat: 4)
        context.insert(food); context.insert(habit); try context.save()
        let initial = try SyncModelAdapter.snapshot(context: context, baseline: [:])
        precondition(initial.count == 2)
        let foodID = food.id
        try SyncModelAdapter.apply(records: initial, context: context)
        let roundTrip = try SyncModelAdapter.snapshot(context: context, baseline: initial)
        precondition(roundTrip == initial)

        let remoteID = UUID().uuidString.lowercased()
        let remote = SyncFoodRecord(id: remoteID, rawInput: "drink", foodName: "Demo drink", brand: nil,
            grams: 200, calories: 10, protein: 0, carbohydrates: 2, fat: 0, createdAt: 1000,
            categoryRawValue: "饮品", mealTypeRawValue: nil, energyUnitRawValue: "kilocalorie", nutritionEstimatedByAI: false)
        var merged = initial
        merged["food:" + remoteID] = try SyncRecordCodec.encode(remote)
        try SyncModelAdapter.apply(records: merged, context: context)
        let all = try context.fetch(FetchDescriptor<FoodEntry>())
        precondition(all.count == 2)
        precondition(all.first(where: { $0.id.uuidString.lowercased() == remoteID })?.suppressHealthKitExport == true)
        precondition(all.first(where: { $0.id == foodID })?.suppressHealthKitExport != true)

        // A web-created record includes explicit nulls; SwiftData's optional
        // encoding must not treat those nulls as an unrelated local edit.
        guard case .object(var webRecord)? = merged["food:" + remoteID] else { fatalError("missing record") }
        webRecord["brand"] = .null
        webRecord["futureField"] = .string("keep me")
        merged["food:" + remoteID] = .object(webRecord)
        try SyncModelAdapter.apply(records: merged, context: context)
        let webRoundTrip = try SyncModelAdapter.snapshot(context: context, baseline: merged)
        precondition(webRoundTrip["food:" + remoteID] == merged["food:" + remoteID])

        var invalid = merged
        invalid["food:not-a-uuid"] = .object([:])
        do { try SyncModelAdapter.apply(records: invalid, context: context); fatalError("invalid record accepted") }
        catch { let count = try context.fetch(FetchDescriptor<FoodEntry>()).count; precondition(count == 2) }
        print("Sync model adapter tests passed")
    }
}
