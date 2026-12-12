import Foundation
import SwiftData
import CryptoKit

struct SyncDispute: Equatable, Identifiable {
    let id: String
    let local: SyncJSONValue?
    let remote: SyncJSONValue?

    static func label(_ value: SyncJSONValue?) -> String {
        guard case .object(let fields)? = value else { return "已删除" }
        let name = fields["foodName"] ?? fields["keyword"]
        let title: String
        if case .string(let text)? = name { title = text } else { title = "记录" }
        let details = ["brand", "categoryRawValue", "mealTypeRawValue", "grams", "calories", "protein", "carbohydrates", "fat",
                       "defaultGrams", "defaultCalories", "defaultProtein", "defaultCarbs", "defaultFat", "usageCount"].compactMap { field -> String? in
            switch fields[field] {
            case .string(let text): return text
            case .number(let number): return "\(field): \(number.formatted())"
            default: return nil
            }
        }
        return ([title] + details).joined(separator: " · ")
    }
}

struct SyncChoice {
    let dispute: SyncDispute
    let keepLocal: Bool
}

enum GitHubSyncCoordinatorError: LocalizedError {
    case busy, localChanged, conflicts([SyncDispute]), possibleDuplicates, backupFailed
    var errorDescription: String? {
        switch self {
        case .busy: return "同步正在进行"
        case .localChanged: return "同步期间本地记录发生变化，请重新同步"
        case .conflicts: return "两端有不同修改。请在 GitHub 数据同步中点立即同步，选择保留的版本。"
        case .possibleDuplicates: return "两台设备存在疑似重复记录，请先核实合并；没有更改记录"
        case .backupFailed: return "无法备份本地数据，已停止同步"
        }
    }
}

@MainActor
enum GitHubSyncCoordinator {
    private static var running = false

    private static func writeProtected(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    private static func directory() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let result = base.appendingPathComponent("GitHubSync", isDirectory: true)
        try FileManager.default.createDirectory(at: result, withIntermediateDirectories: true)
        return result
    }

    static func synchronize(container: ModelContainer, token: String, key: String, choices: [String: SyncChoice] = [:]) async throws -> Int {
        try await synchronize(container: container, transport: GitHubSyncTransport(owner: "ZongyYang", repository: "CalorieCapture-data", token: token, key: key), directory: try directory(), choices: choices)
    }

    static func synchronize(container: ModelContainer, transport: any SyncTransport, directory dir: URL, choices: [String: SyncChoice] = [:]) async throws -> Int {
        guard !running else { throw GitHubSyncCoordinatorError.busy }
        running = true
        defer { running = false }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let baselineURL = dir.appendingPathComponent("baseline.json")
        let baseline: SyncDocument
        let isFirstSync = !FileManager.default.fileExists(atPath: baselineURL.path)
        if !isFirstSync {
            baseline = try SyncDocument.decode(Data(contentsOf: baselineURL))
        } else { baseline = SyncDocument() }

        let original = try SyncModelAdapter.snapshot(context: ModelContext(container), baseline: baseline.records)
        var backup = SyncDocument()
        backup.records = original
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let backupData = try encoder.encode(backup)
            let hash = SHA256.hash(data: backupData).map { String(format: "%02x", $0) }.joined()
            let backupURL = dir.appendingPathComponent("backup-\(hash).json")
            if FileManager.default.fileExists(atPath: backupURL.path) {
                guard try Data(contentsOf: backupURL) == backupData else { throw GitHubSyncCoordinatorError.backupFailed }
            } else {
                try writeProtected(backupData, to: backupURL)
            }
        } catch { throw GitHubSyncCoordinatorError.backupFailed }

        for attempt in 0..<3 {
            let (remote, sha) = try await transport.read()
            // A 404 can mean a lost permission, not a request to delete all records.
            if sha == nil && !isFirstSync { throw GitHubSyncTransportError.missingFile }
            if isFirstSync && SyncDuplicateCheck.containsLikelyDuplicates(local: original, remote: remote.records) {
                throw GitHubSyncCoordinatorError.possibleDuplicates
            }
            // Only honour decisions for the exact pair of records the user saw.
            var resolved = original
            var base = baseline.records
            for (id, choice) in choices where choice.dispute == SyncDispute(id: id, local: original[id], remote: remote.records[id]) {
                base[id] = remote.records[id]
                if !choice.keepLocal { resolved[id] = remote.records[id] }
            }
            let merged: [String: SyncJSONValue]
            do { merged = try SyncMerge.merge(baseline: base, local: resolved, remote: remote.records) }
            catch let conflict as SyncMerge.Conflict {
                throw GitHubSyncCoordinatorError.conflicts(conflict.recordIDs.map {
                    SyncDispute(id: $0, local: original[$0], remote: remote.records[$0])
                })
            }

            // Exercise the entire decode and persistence path without touching the
            // user's data or uploading malformed data.
            if sha != nil && merged == original && merged == baseline.records && merged == remote.records { return merged.count }
            let schema = Schema([FoodEntry.self, FoodPreference.self])
            let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            let scratch = try ModelContainer(for: schema, configurations: [config])
            try SyncModelAdapter.apply(records: merged, context: ModelContext(scratch))

            let current = try SyncModelAdapter.snapshot(context: ModelContext(container), baseline: baseline.records)
            guard current == original else { throw GitHubSyncCoordinatorError.localChanged }
            var next = remote
            next.records = merged
            if merged != remote.records || sha == nil {
                do { _ = try await transport.write(next, sha: sha) }
                catch GitHubSyncTransportError.revisionConflict where attempt < 2 { continue }
            }
            let currentAfterWrite = try SyncModelAdapter.snapshot(context: ModelContext(container), baseline: baseline.records)
            guard currentAfterWrite == original else { throw GitHubSyncCoordinatorError.localChanged }
            if merged != original {
                let context = container.mainContext
                guard !context.hasChanges else { throw GitHubSyncCoordinatorError.localChanged }
                do { try SyncModelAdapter.apply(records: merged, context: context) }
                catch { context.rollback(); throw error }
            }
            try writeProtected(JSONEncoder().encode(next), to: baselineURL)
            // Bound the number of full-size snapshots after a successful sync.
            if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) {
                let backups = files.filter { $0.lastPathComponent.hasPrefix("backup-") && $0.pathExtension == "json" }
                func modified(_ url: URL) -> Date {
                    (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                }
                for file in backups.sorted(by: { modified($0) > modified($1) }).dropFirst(12) {
                    try? FileManager.default.removeItem(at: file)
                }
            }
            return merged.count
        }
        throw GitHubSyncTransportError.revisionConflict
    }
}
