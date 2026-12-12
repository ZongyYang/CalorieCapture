import Foundation

/// A three-way merge of whole records. A missing baseline entry is not a
/// deletion: it means the client has never seen that record before.
enum SyncMerge {
    struct Conflict: Error, Equatable {
        let recordIDs: [String]
    }

    static func merge<Value: Equatable>(
        baseline: [String: Value],
        local: [String: Value],
        remote: [String: Value]
    ) throws -> [String: Value] {
        let ids = Set(baseline.keys).union(local.keys).union(remote.keys)
        var result: [String: Value] = [:]
        var conflicts: [String] = []

        for id in ids {
            let base = baseline[id]
            let ours = local[id]
            let theirs = remote[id]
            let selected: Value?

            if ours == theirs {
                selected = ours
            } else if ours == base {
                selected = theirs
            } else if theirs == base {
                selected = ours
            } else {
                conflicts.append(id)
                continue
            }

            if let selected {
                result[id] = selected
            }
        }
        guard conflicts.isEmpty else {
            throw Conflict(recordIDs: conflicts.sorted())
        }
        return result
    }
}
