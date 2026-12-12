import Foundation

// Synthetic fixture only. Never use this deterministic test key for user records.
@main
struct CipherInteropTests {
    static func main() throws {
        let key = Data(repeating: 7, count: 32).base64EncodedString()
        let url = URL(fileURLWithPath: CommandLine.arguments[2])
        let id = "12345678-1234-1234-1234-123456789abc"
        if CommandLine.arguments[1] == "create" {
            let item = SyncFoodRecord(id: id, rawInput: "苹果", foodName: "苹果", brand: nil, grams: 100,
                calories: 52, protein: 0.3, carbohydrates: 14, fat: 0.2, createdAt: Date().timeIntervalSince1970,
                categoryRawValue: "正餐", mealTypeRawValue: "早餐", energyUnitRawValue: "kilocalorie", nutritionEstimatedByAI: false)
            var document = SyncDocument()
            document.records["food:" + id] = try SyncRecordCodec.encode(item)
            try SyncCipher.encrypt(document, key: key).write(to: url)
        } else {
            let document = try SyncCipher.decrypt(Data(contentsOf: url), key: key)
            let item = try SyncRecordCodec.decode(SyncFoodRecord.self, from: document.records["food:" + id]!)
            precondition(item.calories == 65)
            let habit = try SyncRecordCodec.decode(SyncHabitRecord.self, from: document.records.first(where: { $0.key.hasPrefix("habit:") })!.value)
            precondition(habit.keyword == "燕麦" && habit.defaultGrams == 50)
            print("Swift -> Web Crypto -> Swift passed")
        }
    }
}
