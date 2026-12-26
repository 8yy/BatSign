import test, {after} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync, writeFileSync, mkdtempSync, rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {spawnSync} from 'node:child_process';

// Compile the real importer, replacing only its default filesystem boundary and
// access control. Real coordinated copies, retries, Tasks and files still run;
// BSCore is held at its database-commit callback instead of building the iOS app.
const temp = mkdtempSync(join(tmpdir(), 'batsign-external-import-'));
after(() => rmSync(temp, {recursive: true, force: true}));
const source = readFileSync(new URL('../BatSign/Backend/Observable/ExternalIPAImport.swift', import.meta.url), 'utf8')
  .replace(/\bprivate\s+/g, '')
  .replaceAll('FileManager.default', 'FixtureEnvironment.fileManager');
const fixture = `
import Foundation

final class FixtureFileManager: FileManager, @unchecked Sendable {
    let root: URL
    var failuresRemaining = 0
    var failingSource: URL?
    var copyAttempts = 0
    init(root: URL) { self.root = root; super.init() }
    override func url(for directory: SearchPathDirectory, in domain: SearchPathDomainMask,
                      appropriateFor url: URL?, create shouldCreate: Bool) throws -> URL {
        let result = root.appendingPathComponent(directory == .documentDirectory ? "Documents" : "Support")
        if shouldCreate { try createDirectory(at: result, withIntermediateDirectories: true) }
        return result
    }
    override func copyItem(at source: URL, to destination: URL) throws {
        copyAttempts += 1
        if source.standardizedFileURL == failingSource?.standardizedFileURL, failuresRemaining > 0 {
            failuresRemaining -= 1
            try Data("partial".utf8).write(to: destination)
            throw CocoaError(.fileWriteOutOfSpace)
        }
        try super.copyItem(at: source, to: destination)
    }
}
enum FixtureEnvironment {
    static let fileManager = FixtureFileManager(root: URL(fileURLWithPath: CommandLine.arguments[2]))
}
@MainActor final class AutoSignManager {
    static let shared = AutoSignManager()
    var messages: [String] = []
    func reportInstallOutcome(title: String, message: String, isFailure: Bool = false) {
        messages.append(message)
    }
}
@MainActor final class BSTabSelection {
    static let shared = BSTabSelection()
    var choices: [String] = []
    func requestImportChoice(_ id: String) -> Bool {
        if !choices.contains(id) { choices.append(id) }
        return true
    }
}
@MainActor enum BSHaptics { static func success() {} }
@MainActor final class Storage {
    static let shared = Storage()
    var committedIDs: Set<String> = []
    func requireDurableStore() throws {}
    func committedImportedAppExists(uuid: String) throws -> Bool { committedIDs.contains(uuid) }
}
@MainActor enum BSCore {
    static var staged: URL?
    static var calls = 0
    static var importID: UUID?
    static var completion: ((Error?) -> Void)?
    static func handlePackageFile(_ file: URL, deferSigningForChoice: Bool,
                                 importID: UUID,
                                 completion: @escaping (Error?) -> Void) {
        precondition(deferSigningForChoice, "External imports must not auto-sign")
        staged = file
        calls += 1
        self.importID = importID
        self.completion = completion
    }
    static func complete(_ error: Error?) {
        if error == nil, let id = importID { Storage.shared.committedIDs.insert(id.uuidString) }
        completion?(error)
        completion = nil
        importID = nil
    }
}
struct CheckFailure: Error, CustomStringConvertible {
    let description: String
}
func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    if try !condition() { throw CheckFailure(description: message) }
}
@main struct LifecycleTests {
    @MainActor static func waitUntil(_ predicate: () -> Bool) async throws {
        for _ in 0..<500 {
            if predicate() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw CheckFailure(description: "Timed out waiting for importer callback")
    }
    @MainActor static func main() async throws {
        let fm = FixtureEnvironment.fileManager
        let docs = try fm.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let inbox = docs.appendingPathComponent("Inbox", isDirectory: true)
        try fm.createDirectory(at: inbox, withIntermediateDirectories: true)
        let bytes = Data([0x50, 0x4B, 0x03, 0x04] + Array(repeating: UInt8(0x41), count: 1024))
        let scenario = CommandLine.arguments[1]
        switch scenario {
        case "partial-failure", "partial-retry", "inbox-fallback":
            let source = fm.root.appendingPathComponent("shared.ipa")
            let destination = fm.root.appendingPathComponent("staged.ipa")
            try bytes.write(to: source)
            fm.failingSource = source
            fm.failuresRemaining = scenario == "partial-retry" ? 1 : 5
            let unrelated = Data("unrelated same-name Inbox delivery".utf8)
            if scenario == "inbox-fallback" {
                try unrelated.write(to: inbox.appendingPathComponent(source.lastPathComponent))
            }
            var copyError: Error?
            do { try ExternalIPAImport.copyWithRetries(source, to: destination, fileManager: fm) }
            catch { copyError = error }
            if scenario == "partial-retry" {
                try check(copyError == nil, "A subsequent complete copy must succeed")
                try check(try Data(contentsOf: destination) == bytes, "Staged bytes are partial, not the complete package")
                try check(fm.copyAttempts == 2, "Expected retry was skipped")
            } else {
                try check(copyError != nil, "A failed copy that left partial bytes was incorrectly accepted")
                try check(fm.copyAttempts == 5, "Failed copies must exhaust only the bounded source retries")
                try check(try Data(contentsOf: source) == bytes, "Failed copy changed its original")
                if scenario == "inbox-fallback" {
                    try check(try Data(contentsOf: inbox.appendingPathComponent(source.lastPathComponent)) == unrelated,
                              "Unrelated same-name Inbox data was changed")
                    try check((try? Data(contentsOf: destination)) != unrelated, "Same-name Inbox data was adopted as the provider package")
                }
            }
        case "staging-failure":
            let original = inbox.appendingPathComponent("shared.ipa")
            try bytes.write(to: original)
            fm.failingSource = original
            fm.failuresRemaining = 5 // Only the exact source is retried, never a same-name fallback.
            let importer = ExternalIPAImport()
            try check(importer.receive(original), "Inbox package was not accepted")
            try await waitUntil { importer.importingCount == 0 }
            try check(BSCore.calls == 0, "Partial staging reached the import pipeline")
            try check(try Data(contentsOf: original) == bytes, "Staging failure damaged the Inbox original")
            let staging = fm.root.appendingPathComponent("Support/ExternalImports")
            let deliveries = try ExternalIPAImport.deliveries()
            try check(deliveries.count == 1, "Failed staging lost its recoverable delivery ledger")
            let archive = try ExternalIPAImport.archive(for: deliveries[0])
            try check(!fm.fileExists(atPath: archive.path), "Failed staging published a partial package as ready")
            try check(try fm.contentsOfDirectory(atPath: staging.path).count == 1, "Failed staging duplicated its delivery")
            fm.failuresRemaining = 0
            importer.recoverInboxImports()
            try await waitUntil { BSCore.staged != nil }
            try check(try Data(contentsOf: BSCore.staged!) == bytes, "Retry accepted partial bytes instead of the complete original")
            try check(BSCore.importID == deliveries[0].id, "Staging retry replaced the exact delivery ID")
        case "pending-original", "failed-original", "committed-original":
            let original = inbox.appendingPathComponent("shared.ipa")
            try bytes.write(to: original)
            let importer = ExternalIPAImport()
            try check(importer.receive(original), "Inbox package was not accepted")
            try await waitUntil { BSCore.staged != nil }
            let staged = BSCore.staged!
            try check(try Data(contentsOf: staged) == bytes, "Staging did not preserve the package")
            if scenario == "pending-original" {
                try check(fm.fileExists(atPath: original.path), "Inbox original was removed before the database commit")
                // A new importer models fresh process state while the first
                // pipeline never reports completion (the crash window).
                let relaunchedImporter = ExternalIPAImport()
                relaunchedImporter.recoverInboxImports()
                try await waitUntil { BSCore.calls == 2 }
                try check(try Data(contentsOf: BSCore.staged!) == bytes, "Uncommitted original could not be recovered")
            } else {
                let error: Error? = scenario == "failed-original" ? CocoaError(.fileWriteOutOfSpace) : nil
                BSCore.complete(error)
                try await waitUntil { importer.importingCount == 0 }
                try check(fm.fileExists(atPath: original.path) == (error != nil),
                          error != nil ? "Failed import deleted the recoverable original" : "Committed import left its Inbox original")
                if error == nil {
                    try check(!fm.fileExists(atPath: staged.deletingLastPathComponent().path), "Committed staging folder was not cleaned")
                } else {
                    try check(try Data(contentsOf: staged) == bytes, "Failed import lost the recoverable owned archive")
                    let deliveries = try ExternalIPAImport.deliveries()
                    try check(deliveries.count == 1, "Failed import lost or duplicated its replay record")
                    importer.recoverInboxImports()
                    try await waitUntil { BSCore.calls == 2 }
                    try check(BSCore.importID == deliveries[0].id, "Failed import retry changed its exact delivery identity")
                    try check(try Data(contentsOf: BSCore.staged!) == bytes, "Failed import retry did not retain complete bytes")
                }
                try check(BSTabSelection.shared.choices.count == (error == nil ? 1 : 0), "Import choice did not follow commit")
            }
        case "rejected-recovery":
            let original = inbox.appendingPathComponent("generic-data")
            let rejectedBytes = Data("not an app package; preserve these bytes".utf8)
            try rejectedBytes.write(to: original)
            let importer = ExternalIPAImport()
            importer.recoverInboxImports()
            try await waitUntil { importer.importingCount == 0 }
            importer.recoverInboxImports()
            try await waitUntil { importer.importingCount == 0 }
            let relaunchedImporter = ExternalIPAImport()
            relaunchedImporter.recoverInboxImports()
            try await waitUntil { relaunchedImporter.importingCount == 0 }
            try check(AutoSignManager.shared.messages.count == 1, "Rejected file produced another alert on activation/relaunch")
            try check(BSCore.calls == 0, "Rejected data reached the import pipeline")
            let entries = fm.enumerator(at: docs, includingPropertiesForKeys: [.isRegularFileKey])!
            let preserved = entries.compactMap { $0 as? URL }.filter { (try? Data(contentsOf: $0)) == rejectedBytes }
            try check(preserved.count == 1, "Rejected input must remain recoverable with identical bytes")
            try check(AutoSignManager.shared.messages[0].contains("RejectedImports"), "Failure must tell the user where rejected data was preserved")
            // A new delivery at the same Inbox name must not inherit rejection.
            try bytes.write(to: original)
            relaunchedImporter.recoverInboxImports()
            try await waitUntil { BSCore.staged != nil }
            try check(BSCore.calls == 1, "A replacement ZIP at a rejected name was not imported")
        case "rejected-preservation-failure":
            let original = inbox.appendingPathComponent("generic-data")
            let bytes = Data("preserve despite destination error".utf8)
            try bytes.write(to: original)
            // A file at the directory's path forces createDirectory to fail.
            try Data("existing user data".utf8).write(to: docs.appendingPathComponent("RejectedImports"))
            let importer = ExternalIPAImport()
            importer.recoverInboxImports()
            try await waitUntil { importer.importingCount == 0 }
            try check(try Data(contentsOf: original) == bytes, "Failed rejection preservation deleted user data")
            try check(AutoSignManager.shared.messages.count == 1, "Preservation failure was silent")
            try check(AutoSignManager.shared.messages[0].contains("has not been deleted"), "Failed move incorrectly claimed successful preservation")
            try check(BSCore.calls == 0, "Rejected file reached import after preservation failed")
        case "rejected-name-collision":
            let original = inbox.appendingPathComponent("generic-data")
            let importer = ExternalIPAImport()
            let first = Data("first rejected document".utf8), second = Data("second rejected document".utf8)
            try first.write(to: original)
            importer.recoverInboxImports()
            try await waitUntil { importer.importingCount == 0 }
            try second.write(to: original)
            importer.recoverInboxImports()
            try await waitUntil { importer.importingCount == 0 }
            importer.recoverInboxImports()
            try await waitUntil { importer.importingCount == 0 }
            try check(AutoSignManager.shared.messages.count == 2, "Each rejected delivery must report exactly once")
            let entries = fm.enumerator(at: docs, includingPropertiesForKeys: [.isRegularFileKey])!
            let preserved = entries.compactMap { $0 as? URL }.compactMap { try? Data(contentsOf: $0) }
            try check(preserved.contains(first) && preserved.contains(second), "Same-name rejected deliveries overwrote user data")
        case "external-success":
            let source = fm.root.appendingPathComponent("provider.ipa")
            try bytes.write(to: source)
            let importer = ExternalIPAImport()
            try check(importer.receive(source), "Provider package was not accepted")
            try await waitUntil { BSCore.staged != nil }
            BSCore.complete(nil)
            try await waitUntil { importer.importingCount == 0 }
            try check(fm.fileExists(atPath: source.path), "Successful import deleted a non-Inbox provider original")
        default: throw CheckFailure(description: "Unknown scenario")
        }
        print("PASS: " + scenario)
    }
}
`;
const swift = join(temp, 'runtime.swift');
const binary = join(temp, 'runtime');
writeFileSync(swift, source + '\n' + fixture);
const build = spawnSync('swiftc', ['-swift-version', '5', '-parse-as-library', swift, '-o', binary], {
  encoding: 'utf8', timeout: 60000,
});
assert.equal(build.status, 0, build.stderr);

for (const scenario of [
  'partial-failure', 'partial-retry', 'inbox-fallback', 'staging-failure',
  'pending-original', 'failed-original', 'committed-original',
  'rejected-recovery', 'rejected-name-collision', 'rejected-preservation-failure', 'external-success',
]) {
  test(`external import lifecycle: ${scenario}`, () => {
    const root = mkdtempSync(join(temp, `${scenario}-`));
    const run = spawnSync(binary, [scenario, root], {encoding: 'utf8', timeout: 15000});
    assert.equal(run.status, 0, (run.stdout + run.stderr).slice(0, 3500));
    assert.match(run.stdout, new RegExp(`PASS: ${scenario}`));
  });
}
