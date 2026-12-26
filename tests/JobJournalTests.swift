import Foundation

@main struct JobJournalTests {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        try FileManager.default.createDirectory(at: DownloadManager.stagingDirectory, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("journal.json")
        let defaults = UserDefaults(suiteName: "journal-tests-\(UUID().uuidString)")!
        let journal = BSJobJournal(fileURL: file, defaults: defaults)
        let a = URL(string: "https://example.test/a.ipa")!
        let b = URL(string: "https://example.test/b.ipa")!
        let packageA = DownloadManager.stagingDirectory.appendingPathComponent("a.ipa")
        let packageB = DownloadManager.stagingDirectory.appendingPathComponent("b.ipa")
        try Data([1]).write(to: packageA)
        try Data([2]).write(to: packageB)
        journal.record(transfer: "a", url: a, bundleID: "app.a", name: "A")
        journal.stage(transfer: "a", package: packageA)
        journal.record(transfer: "b", url: b, bundleID: "app.b", name: "B")
        journal.stage(transfer: "b", package: packageB)
        expect(journal.clearIf(transferID: "b"), "second concurrent transfer must own a recoverable journal record")
        expect(journal.pending?.transferID == "a", "clearing B preserves A")
        expect(FileManager.default.fileExists(atPath: packageA.path), "clearing B preserves A's staged package")
        expect(!FileManager.default.fileExists(atPath: packageB.path), "clearing B removes B's staged package")
        let reloaded = BSJobJournal(fileURL: file, defaults: defaults)
        expect(reloaded.pendingJobs.count == 1, "relaunch retains only A")
        expect(reloaded.pending(transferID: "a")?.localPackagePath == packageA.path, "relaunch retains keyed staging")
        expect(reloaded.noteAttempt(expectedTransferID: "a", expectedSigningUUID: nil)?.attempts == 1, "attempt is keyed")
        reloaded.record(transfer: "a", url: a, bundleID: nil, name: nil)
        expect(reloaded.pending?.attempts == 1 && reloaded.pending?.localPackagePath == packageA.path, "re-record retains attempts and staged bytes")
        reloaded.record(transfer: "c", url: a, bundleID: "app.a", name: "C")
        expect(reloaded.pending(transferID: nil, url: a) == nil, "ambiguous URL never picks a transfer")
        expect(reloaded.pending(transferID: "a", url: a)?.transferID == "a", "task ID resolves duplicate URL")
        expect(reloaded.pending(transferID: "missing", url: a) == nil, "stale task ID never falls back to another owner")
        expect(reloaded.pending(transferID: "a", url: b) == nil, "task ID must also match request URL")
        expect(!reloaded.clearIf(jobUUID: "unknown", bundleID: "app.a"), "bundle-only ambiguous completion preserves both transfers")
        expect(reloaded.record(signing: "sign", name: nil), "signing admits a distinct key beside transfers")
        expect(reloaded.pendingJobs.count == 3 && reloaded.pending(transferID: "a")?.localPackagePath == packageA.path, "signing admission preserves unrelated transfer owners and staged package")
        expect(!reloaded.record(signing: "a", name: nil), "signing cannot replace a transfer with the same ID")
        expect(reloaded.clearIf(jobUUID: "sign", bundleID: nil), "clear signing without clearing transfers")
        var stale = reloaded.pending(transferID: "a")!
        stale.url = b.absoluteString
        expect(!reloaded.clearIf(owner: stale, reason: "stale"), "stale owner cannot clear another URL")
        expect(reloaded.clearIf(transferID: "c"), "clear duplicate URL by ID")
        expect(reloaded.clearIf(transferID: "a"), "clear final job")
        defaults.set(try JSONEncoder().encode(stale), forKey: "BatSign.pendingJob")
        expect(BSJobJournal(fileURL: file, defaults: defaults).pending == nil, "empty file tombstone prevents stale defaults resurrection")
        defaults.removeObject(forKey: "BatSign.pendingJob")

        let legacy = BSPendingJob(url: a.absoluteString, transferID: "legacy", bundleID: "app.legacy", name: "Legacy", localPackagePath: packageA.path, attempts: 2)
        let legacyFile = root.appendingPathComponent("legacy.json")
        try JSONEncoder().encode(legacy).write(to: legacyFile)
        let migrated = BSJobJournal(fileURL: legacyFile, defaults: defaults)
        expect(migrated.pending?.attempts == 2, "single-object file migration retains attempts")
        expect(migrated.pending?.localPackagePath == packageA.path, "single-object migration retains staged path")
        let migratedData = try Data(contentsOf: legacyFile)
        expect((try? JSONDecoder().decode([String: BSPendingJob].self, from: migratedData))?["legacy"] != nil, "legacy file migrates atomically to dictionary")
        let defaultsFile = root.appendingPathComponent("defaults.json")
        defaults.set(try JSONEncoder().encode(legacy), forKey: "BatSign.pendingJob")
        expect(BSJobJournal(fileURL: defaultsFile, defaults: defaults).pending?.transferID == "legacy", "defaults migration retains owner")
        expect(defaults.data(forKey: "BatSign.pendingJob") == nil, "successful migration retires defaults")

        let failedFile = root.appendingPathComponent("missing-parent/journal.json")
        defaults.set(try JSONEncoder().encode(legacy), forKey: "BatSign.pendingJob")
        try Data([3]).write(to: packageA)
        let failedMigration = BSJobJournal(fileURL: failedFile, defaults: defaults)
        expect(defaults.data(forKey: "BatSign.pendingJob") != nil, "failed migration preserves durable legacy copy")
        expect(!failedMigration.clearIf(transferID: "legacy"), "failed clear does not mutate memory or remove package")
        expect(failedMigration.pending?.transferID == "legacy", "failed clear retains owner")
        expect(FileManager.default.fileExists(atPath: packageA.path), "failed clear preserves staged bytes")
        failedMigration.record(transfer: "new", url: b, bundleID: nil, name: nil)
        expect(failedMigration.pendingJobs.count == 1, "failed record retains previous dictionary")
        defaults.removeObject(forKey: "BatSign.pendingJob")

        let signingFile = root.appendingPathComponent("signing.json")
        let signing = BSJobJournal(fileURL: signingFile, defaults: defaults)
        expect(signing.record(signing: "sign", name: "Signing"), "empty journal admits standalone signing")
        expect(signing.record(signing: "other", name: nil), "distinct signing keys coexist")
        expect(signing.noteAttempt(expectedTransferID: "sign", expectedSigningUUID: "sign")?.attempts == 1, "signing retry budget advances by owner")
        expect(signing.record(signing: "sign", name: "Signing again") && signing.pending(transferID: "sign")?.attempts == 1, "idempotent signing retains retry budget")
        expect(!signing.record(transfer: "sign", url: a, bundleID: nil, name: nil), "transfer cannot replace signing with the same ID")
        expect(signing.noteAttempt(expectedTransferID: "sign", expectedSigningUUID: "wrong") == nil, "attempt rejects stale signing identity")
        expect(signing.clearIf(jobUUID: "sign", bundleID: nil), "signing completion clears exact identity")
        expect(signing.pendingJobs.count == 1 && signing.pending(transferID: "other")?.signingUUID == "other", "signing completion preserves the other signing owner")
        let shared = BSJobJournal(fileURL: root.appendingPathComponent("shared.json"), defaults: defaults)
        shared.record(transfer: "shared-a", url: a, bundleID: nil, name: nil)
        shared.record(transfer: "shared-b", url: b, bundleID: nil, name: nil)
        shared.stage(transfer: "shared-a", package: packageA)
        shared.stage(transfer: "shared-b", package: packageA)
        expect(shared.clearIf(transferID: "shared-a"), "shared path first owner clears")
        expect(FileManager.default.fileExists(atPath: packageA.path), "shared staged path survives while another job owns it")
        expect(shared.clearIf(transferID: "shared-b"), "shared path last owner clears")
        expect(!FileManager.default.fileExists(atPath: packageA.path), "last owner removes shared staged bytes")

        let parallelFile = root.appendingPathComponent("parallel.json")
        let parallel = BSJobJournal(fileURL: parallelFile, defaults: defaults)
        DispatchQueue.concurrentPerform(iterations: 100) { index in
            parallel.record(transfer: "t-\(index)", url: a, bundleID: nil, name: nil)
        }
        expect(parallel.pendingJobs.count == 100, "concurrent writes retain all transfer owners")
        expect(BSJobJournal(fileURL: parallelFile, defaults: defaults).pendingJobs.count == 100, "concurrent snapshot persists all owners")
        DispatchQueue.concurrentPerform(iterations: 50) { index in
            _ = parallel.clearIf(transferID: "t-\(index)")
        }
        expect(BSJobJournal(fileURL: parallelFile, defaults: defaults).pendingJobs.count == 50, "concurrent keyed clears preserve remaining owners")
        print("PASS journal: concurrent retention, keyed staging/clear, reload, attempts, task matching, ambiguous bundles, migration, tombstones, write failure, 100 concurrent writers/50 clears")
    }
    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fatalError("FAIL: \(message)") }
    }
}
