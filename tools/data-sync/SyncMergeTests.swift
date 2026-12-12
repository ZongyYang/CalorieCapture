import Foundation

@main
struct SyncMergeTests {
    static func main() throws {
        func check(_ name: String, _ actual: [String: String], _ expected: [String: String]) {
            guard actual == expected else {
                fatalError("\(name): expected \(expected), got \(actual)")
            }
        }

        check("initial union", try SyncMerge.merge(baseline: [:], local: ["a": "one"], remote: ["b": "two"]), ["a": "one", "b": "two"])
        check("local edit", try SyncMerge.merge(baseline: ["a": "old"], local: ["a": "new"], remote: ["a": "old"]), ["a": "new"])
        check("remote edit", try SyncMerge.merge(baseline: ["a": "old"], local: ["a": "old"], remote: ["a": "new"]), ["a": "new"])
        check("local deletion", try SyncMerge.merge(baseline: ["a": "old"], local: [:], remote: ["a": "old"]), [:])
        check("remote deletion", try SyncMerge.merge(baseline: ["a": "old"], local: ["a": "old"], remote: [:]), [:])
        check("identical edits", try SyncMerge.merge(baseline: ["a": "old"], local: ["a": "new"], remote: ["a": "new"]), ["a": "new"])
        check("unseen remote", try SyncMerge.merge(baseline: [:], local: [:], remote: ["a": "new"]), ["a": "new"])

        do {
            _ = try SyncMerge.merge(baseline: ["a": "old"], local: [:], remote: ["a": "new"])
            fatalError("delete versus edit must conflict")
        } catch let conflict as SyncMerge.Conflict {
            precondition(conflict.recordIDs == ["a"])
        }
        do {
            _ = try SyncMerge.merge(baseline: ["a": "old"], local: ["a": "local"], remote: ["a": "remote"])
            fatalError("concurrent edits must conflict")
        } catch is SyncMerge.Conflict {}
        let document = try SyncDocument.decode(Data("{\"schemaVersion\":1,\"records\":{\"food:1\":{\"flag\":true,\"count\":1,\"extra\":null}}}".utf8))
        let roundTrip = try SyncDocument.decode(JSONEncoder().encode(document))
        precondition(roundTrip == document)
        do {
            _ = try SyncDocument.decode(Data("{\"schemaVersion\":2,\"records\":{}}".utf8))
            fatalError("unsupported version must fail")
        } catch is SyncDocumentError {}
        print("Sync merge tests passed")
    }
}
