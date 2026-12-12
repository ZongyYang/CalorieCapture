import Foundation

enum SyncDuplicateCheck {
    private static func normalized(_ value: SyncJSONValue?) -> SyncJSONValue {
        switch value {
        case .string(let text): return .string(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        case nil, .null: return .null
        default: return value!
        }
    }

    static func containsLikelyDuplicates(local: [String: SyncJSONValue], remote: [String: SyncJSONValue]) -> Bool {
        for (key, value) in local where key.hasPrefix("food:") || key.hasPrefix("habit:") {
            guard remote[key] == nil, case .object(let left) = value,
                  case .number(let leftDate)? = left["createdAt"] else { continue }
            let fields = key.hasPrefix("food:")
                ? ["foodName", "brand", "grams", "calories", "protein", "carbohydrates", "fat"]
                : ["keyword", "brand", "defaultDescription", "defaultGrams", "defaultCalories", "defaultProtein", "defaultCarbs", "defaultFat"]
            for (otherKey, otherValue) in remote where otherKey != key && otherKey.split(separator: ":").first == key.split(separator: ":").first {
                guard case .object(let right) = otherValue,
                      case .number(let rightDate)? = right["createdAt"],
                      abs(leftDate - rightDate) < 2 else { continue }
                if fields.allSatisfy({ normalized(left[$0]) == normalized(right[$0]) }) { return true }
            }
        }
        return false
    }
}
