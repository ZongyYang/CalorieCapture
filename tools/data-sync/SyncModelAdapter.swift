import Foundation
import SwiftData

enum SyncModelAdapter {
    static let foodFields: Set<String> = ["id", "rawInput", "foodName", "brand", "grams", "calories", "protein", "carbohydrates", "fat", "createdAt", "categoryRawValue", "mealTypeRawValue", "energyUnitRawValue", "nutritionEstimatedByAI"]
    static let habitFields: Set<String> = ["id", "keyword", "brand", "defaultDescription", "createdAt", "usageCount", "categoryRawValue", "energyUnitRawValue", "defaultGrams", "defaultCalories", "defaultProtein", "defaultCarbs", "defaultFat", "caloriesPer100", "proteinPer100", "carbsPer100", "fatPer100"]

    static func snapshot(context: ModelContext, baseline: [String: SyncJSONValue]) throws -> [String: SyncJSONValue] {
        var records = baseline.filter { !$0.key.hasPrefix("food:") && !$0.key.hasPrefix("habit:") }
        for entry in try context.fetch(FetchDescriptor<FoodEntry>()) {
            let id = entry.id.uuidString.lowercased()
            let record = SyncFoodRecord(id: id, rawInput: entry.rawInput, foodName: entry.foodName,
                brand: entry.brand, grams: entry.grams, calories: entry.calories, protein: entry.protein,
                carbohydrates: entry.carbohydrates, fat: entry.fat, createdAt: entry.createdAt.timeIntervalSince1970,
                categoryRawValue: entry.categoryRawValue, mealTypeRawValue: entry.mealTypeRawValue,
                energyUnitRawValue: entry.energyUnitRawValue, nutritionEstimatedByAI: entry.nutritionEstimatedByAI)
            let key = "food:" + id
            guard records[key] == nil else { throw SyncModelError.duplicateID }
            records[key] = try preservingUnknown(try SyncRecordCodec.encode(record), baseline[key], known: foodFields)
        }
        for habit in try context.fetch(FetchDescriptor<FoodPreference>()) {
            let id = habit.id.uuidString.lowercased()
            let record = SyncHabitRecord(id: id, keyword: habit.keyword, brand: habit.brand,
                defaultDescription: habit.defaultDescription, createdAt: habit.createdAt.timeIntervalSince1970,
                usageCount: habit.usageCount, categoryRawValue: habit.categoryRawValue,
                energyUnitRawValue: habit.energyUnitRawValue, defaultGrams: habit.defaultGrams,
                defaultCalories: habit.defaultCalories, defaultProtein: habit.defaultProtein,
                defaultCarbs: habit.defaultCarbs, defaultFat: habit.defaultFat, caloriesPer100: habit.caloriesPer100,
                proteinPer100: habit.proteinPer100, carbsPer100: habit.carbsPer100, fatPer100: habit.fatPer100)
            let key = "habit:" + id
            guard records[key] == nil else { throw SyncModelError.duplicateID }
            records[key] = try preservingUnknown(try SyncRecordCodec.encode(record), baseline[key], known: habitFields)
        }
        return records
    }

    private static func preservingUnknown(_ current: SyncJSONValue, _ previous: SyncJSONValue?, known: Set<String>) throws -> SyncJSONValue {
        guard case .object(var fields) = current else { throw SyncModelError.invalidRecord }
        if case .object(let old)? = previous {
            for (key, value) in old where !known.contains(key) { fields[key] = value }
            for (key, value) in old where known.contains(key) && fields[key] == nil && value == .null { fields[key] = .null }
        }
        return .object(fields)
    }

    /// Validate the complete remote snapshot before modifying the local store.
    static func apply(records: [String: SyncJSONValue], context: ModelContext) throws {
        var foods: [UUID: SyncFoodRecord] = [:]
        var habits: [UUID: SyncHabitRecord] = [:]
        for (key, value) in records {
            if key.hasPrefix("food:") {
                let record = try SyncRecordCodec.decode(SyncFoodRecord.self, from: value)
                guard let id = UUID(uuidString: record.id), key == "food:" + id.uuidString.lowercased(),
                      !record.foodName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      [record.createdAt, record.grams, record.calories, record.protein, record.carbohydrates, record.fat].allSatisfy(\.isFinite),
                      [record.grams, record.calories, record.protein, record.carbohydrates, record.fat].allSatisfy({ $0 >= 0 })
                else { throw SyncModelError.invalidRecord }
                foods[id] = record
            } else if key.hasPrefix("habit:") {
                let record = try SyncRecordCodec.decode(SyncHabitRecord.self, from: value)
                guard let id = UUID(uuidString: record.id), key == "habit:" + id.uuidString.lowercased(),
                      !record.keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      record.createdAt.isFinite, record.usageCount >= 0,
                      [record.defaultGrams, record.defaultCalories, record.defaultProtein, record.defaultCarbs, record.defaultFat,
                       record.caloriesPer100, record.proteinPer100, record.carbsPer100, record.fatPer100]
                        .compactMap({ $0 }).allSatisfy({ $0.isFinite && $0 >= 0 }) else { throw SyncModelError.invalidRecord }
                habits[id] = record
            }
        }
        let existingFoods = try context.fetch(FetchDescriptor<FoodEntry>())
        let existingHabits = try context.fetch(FetchDescriptor<FoodPreference>())
        guard Set(existingFoods.map(\.id)).count == existingFoods.count,
              Set(existingHabits.map(\.id)).count == existingHabits.count else { throw SyncModelError.duplicateID }

        for entry in existingFoods {
            guard let record = foods.removeValue(forKey: entry.id) else { context.delete(entry); continue }
            update(entry, from: record)
        }
        for (id, record) in foods {
            let entry = FoodEntry(rawInput: record.rawInput, foodName: record.foodName, brand: record.brand,
                grams: record.grams, calories: record.calories, protein: record.protein,
                carbohydrates: record.carbohydrates, fat: record.fat)
            entry.id = id
            // Imported records are not re-exported as new HealthKit samples by this device.
            entry.suppressHealthKitExport = true
            update(entry, from: record)
            context.insert(entry)
        }
        for habit in existingHabits {
            guard let record = habits.removeValue(forKey: habit.id) else { context.delete(habit); continue }
            update(habit, from: record)
        }
        for (id, record) in habits {
            let habit = FoodPreference(keyword: record.keyword, brand: record.brand, defaultDescription: record.defaultDescription)
            habit.id = id
            update(habit, from: record)
            context.insert(habit)
        }
        try context.save()
    }

    private static func update(_ entry: FoodEntry, from record: SyncFoodRecord) {
        entry.rawInput = record.rawInput; entry.foodName = record.foodName; entry.brand = record.brand
        entry.grams = record.grams; entry.calories = record.calories; entry.protein = record.protein
        entry.carbohydrates = record.carbohydrates; entry.fat = record.fat
        entry.createdAt = Date(timeIntervalSince1970: record.createdAt)
        entry.categoryRawValue = record.categoryRawValue; entry.mealTypeRawValue = record.mealTypeRawValue
        entry.energyUnitRawValue = record.energyUnitRawValue; entry.nutritionEstimatedByAI = record.nutritionEstimatedByAI
    }

    private static func update(_ habit: FoodPreference, from record: SyncHabitRecord) {
        habit.keyword = record.keyword; habit.brand = record.brand; habit.defaultDescription = record.defaultDescription
        habit.createdAt = Date(timeIntervalSince1970: record.createdAt); habit.usageCount = record.usageCount
        habit.categoryRawValue = record.categoryRawValue; habit.energyUnitRawValue = record.energyUnitRawValue
        habit.defaultGrams = record.defaultGrams; habit.defaultCalories = record.defaultCalories
        habit.defaultProtein = record.defaultProtein; habit.defaultCarbs = record.defaultCarbs; habit.defaultFat = record.defaultFat
        habit.caloriesPer100 = record.caloriesPer100; habit.proteinPer100 = record.proteinPer100
        habit.carbsPer100 = record.carbsPer100; habit.fatPer100 = record.fatPer100
    }
}

enum SyncModelError: LocalizedError {
    case duplicateID, invalidRecord
    var errorDescription: String? { "记录格式不正确或 ID 重复，已停止同步。" }
}
