import Foundation

/// JSON values keep the full record, including fields added by a newer client.
indirect enum SyncJSONValue: Codable, Equatable {
    case null, boolean(Bool), number(Double), string(String)
    case array([SyncJSONValue]), object([String: SyncJSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .boolean(value) }
        else if let value = try? container.decode(Double.self), value.isFinite { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([SyncJSONValue].self) { self = .array(value) }
        else { self = .object(try container.decode([String: SyncJSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .boolean(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

struct SyncDocument: Codable, Equatable {
    var schemaVersion = 1
    var records: [String: SyncJSONValue] = [:]
    var extraFields: [String: SyncJSONValue] = [:]

    private struct Key: CodingKey {
        let stringValue: String
        init?(stringValue: String) { self.stringValue = stringValue }
        let intValue: Int? = nil
        init?(intValue: Int) { return nil }
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        schemaVersion = try container.decode(Int.self, forKey: Key(stringValue: "schemaVersion")!)
        records = try container.decode([String: SyncJSONValue].self, forKey: Key(stringValue: "records")!)
        for key in container.allKeys where key.stringValue != "schemaVersion" && key.stringValue != "records" {
            extraFields[key.stringValue] = try container.decode(SyncJSONValue.self, forKey: key)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        try container.encode(schemaVersion, forKey: Key(stringValue: "schemaVersion")!)
        try container.encode(records, forKey: Key(stringValue: "records")!)
        for (name, value) in extraFields where name != "schemaVersion" && name != "records" {
            try container.encode(value, forKey: Key(stringValue: name)!)
        }
    }

    static func decode(_ data: Data) throws -> SyncDocument {
        let document = try JSONDecoder().decode(SyncDocument.self, from: data)
        guard document.schemaVersion == 1 else { throw SyncDocumentError.unsupportedVersion }
        return document
    }
}

enum SyncDocumentError: Error { case unsupportedVersion }
