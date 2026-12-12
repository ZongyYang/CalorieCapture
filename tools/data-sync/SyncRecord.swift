import Foundation

/// Times are Unix seconds (including fractional seconds); energy is kcal.
/// The amount field is grams for food and millilitres for drinks.
struct SyncFoodRecord: Codable, Equatable {
    var id: String
    var rawInput: String
    var foodName: String
    var brand: String?
    var grams: Double
    var calories: Double
    var protein: Double
    var carbohydrates: Double
    var fat: Double
    var createdAt: Double
    var categoryRawValue: String?
    var mealTypeRawValue: String?
    var energyUnitRawValue: String?
    var nutritionEstimatedByAI: Bool?
}

struct SyncHabitRecord: Codable, Equatable {
    var id: String
    var keyword: String
    var brand: String?
    var defaultDescription: String
    var createdAt: Double
    var usageCount: Int
    var categoryRawValue: String?
    var energyUnitRawValue: String?
    var defaultGrams: Double?
    var defaultCalories: Double?
    var defaultProtein: Double?
    var defaultCarbs: Double?
    var defaultFat: Double?
    var caloriesPer100: Double?
    var proteinPer100: Double?
    var carbsPer100: Double?
    var fatPer100: Double?
}

enum SyncRecordCodec {
    static func encode<T: Encodable>(_ value: T) throws -> SyncJSONValue {
        try JSONDecoder().decode(SyncJSONValue.self, from: JSONEncoder().encode(value))
    }

    static func decode<T: Decodable>(_ type: T.Type, from value: SyncJSONValue) throws -> T {
        try JSONDecoder().decode(type, from: JSONEncoder().encode(value))
    }
}
