import test, {after} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync, writeFileSync, mkdtempSync, rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {spawnSync} from 'node:child_process';

// Real importer, filesystem, coordinator and Tasks. Only iOS collaborators and
// the container root are substituted. Each crash/replay phase is a new process.
const temp = mkdtempSync(join(tmpdir(), 'batsign-durable-import-'));
after(() => rmSync(temp, {recursive: true, force: true}));
const source = readFileSync(new URL('../BatSign/Backend/Observable/ExternalIPAImport.swift', import.meta.url), 'utf8')
  .replace(/\bprivate\s+/g, '')
  .replaceAll('FileManager.default', 'Environment.fm');
const fixture = `
import Foundation
final class FixtureFileManager: FileManager, @unchecked Sendable {
    let root: URL
    init(_ root: URL) { self.root = root; super.init() }
    override func url(for directory: SearchPathDirectory, in domain: SearchPathDomainMask,
                      appropriateFor url: URL?, create: Bool) throws -> URL {
        let result = root.appendingPathComponent(directory == .documentDirectory ? "Documents" : "Support")
        if create { try createDirectory(at: result, withIntermediateDirectories: true) }
        return result
    }
}
enum Environment {
    static let fm = FixtureFileManager(URL(fileURLWithPath: CommandLine.arguments[2]))
    static let defaults = UserDefaults.standard
}
@MainActor final class Storage {
    static let shared = Storage()
    var isPersistentStoreAvailable = true
    var isPersistentStoreDurable = true
    var lookupFails = false
    var database: URL { Environment.fm.root.appendingPathComponent("database.json") }
    func requireDurableStore() throws {
        if !isPersistentStoreAvailable || !isPersistentStoreDurable { throw CocoaError(.persistentStoreSave) }
    }
    func committedImportedAppExists(uuid: String) throws -> Bool {
        try requireDurableStore()
        if lookupFails { throw CocoaError(.persistentStoreOperation) }
        return ids.contains(uuid)
    }
    var ids: [String] {
        (try? JSONDecoder().decode([String].self, from: Data(contentsOf: database))) ?? []
    }
    func commit(_ id: String) throws {
        var saved = ids
        if !saved.contains(id) { saved.append(id) }
        try JSONEncoder().encode(saved).write(to: database, options: .atomic)
    }
}
@MainActor final class AutoSignManager {
    static let shared = AutoSignManager()
    var failures = 0
    func reportInstallOutcome(title: String, message: String, isFailure: Bool = false) {
        if isFailure { failures += 1 }
    }
}
@MainActor final class BSTabSelection {
    static let shared = BSTabSelection()
    var choices: [String] = []
    var accepts = true
    func requestImportChoice(_ id: String) -> Bool {
        if !accepts { return false }
        if !choices.contains(id) { choices.append(id) }
        return true
    }
}
@MainActor enum BSHaptics { static func success() {} }
@MainActor enum BSCore {
    struct Call {
        let file: URL
        let id: String
        let imported: (@MainActor (String) -> Void)?
        let completion: (Error?) -> Void
    }
    static var calls: [Call] = []
    static func handlePackageFile(_ file: URL, deferSigningForChoice: Bool,
                                 importID: UUID? = nil,
                                 onImported: (@MainActor (String) -> Void)? = nil,
                                 completion: @escaping (Error?) -> Void) {
        calls.append(Call(file: file, id: importID?.uuidString ?? UUID().uuidString,
                          imported: onImported, completion: completion))
    }
    static func complete(_ index: Int, error: Error? = nil) throws {
        let call = calls[index]
        if error == nil {
            if Storage.shared.isPersistentStoreDurable { try Storage.shared.commit(call.id) }
            call.imported?(call.id)
        }
        call.completion(error)
    }
}
struct Failure: Error, CustomStringConvertible { let description: String }
func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    if try !condition() { throw Failure(description: message) }
}
@main struct DurableImportTests {
    @MainActor static func wait(_ predicate: () -> Bool) async throws {
        for _ in 0..<700 {
            if predicate() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw Failure(description: "Timed out waiting for durable delivery replay")
    }
    @MainActor static func main() async throws {
        let scenario = CommandLine.arguments[1], phase = CommandLine.arguments[3]
        let fm = Environment.fm, root = fm.root
        let inbox = root.appendingPathComponent("Documents/Inbox")
        try fm.createDirectory(at: inbox, withIntermediateDirectories: true)
        let bytes = Data([0x50, 0x4b, 0x03, 0x04] + Array(repeating: UInt8(0x41), count: 64))
        let savedCalls = root.appendingPathComponent("calls.json")
        if phase == "seed" {
            if scenario == "rejected-replay" {
                let source = inbox.appendingPathComponent("generic-data")
                try Data("not a package".utf8).write(to: source)
                let importer = ExternalIPAImport()
                _ = importer.receive(source)
                try await wait { importer.importingCount == 0 }
                try check(AutoSignManager.shared.failures == 1, "Initial rejection was not reported")
                print("PASS seed " + scenario); return
            }
            if scenario == "ambiguous-same-name" {
                let missing = root.appendingPathComponent("gone/shared.ipa")
                let other = inbox.appendingPathComponent("shared.ipa")
                try bytes.write(to: other)
                let importer = ExternalIPAImport()
                _ = importer.receive(missing)
                try await wait { importer.importingCount == 0 || !BSCore.calls.isEmpty }
                try check(BSCore.calls.isEmpty, "Missing exact input substituted an unrelated same-name Inbox package")
                try check(try Data(contentsOf: other) == bytes, "Ambiguous Inbox input was changed")
                print("PASS " + scenario); return
            }
            let source = (scenario == "fallback-memory" || scenario == "replacement-inbox")
                ? inbox.appendingPathComponent("shared.ipa") : root.appendingPathComponent("shared.ipa")
            try bytes.write(to: source)
            let importer = ExternalIPAImport()
            if scenario == "fallback-memory" { Storage.shared.isPersistentStoreDurable = false }
            _ = importer.receive(source)
            try await wait { !BSCore.calls.isEmpty || importer.importingCount == 0 }
            if scenario == "fallback-memory" {
                if !BSCore.calls.isEmpty {
                    try BSCore.complete(0) // A memory-only save must never authorize cleanup.
                    try await wait { importer.importingCount == 0 }
                }
                try check(fm.fileExists(atPath: source.path), "Memory fallback save deleted the Inbox original")
                try check(AutoSignManager.shared.failures > 0, "Non-durable storage did not produce an error outcome")
                print("PASS seed " + scenario); return
            }
            try check(BSCore.calls.count == 1, "Delivery never reached import")
            if scenario == "multiple-deliveries" {
                let second = root.appendingPathComponent("other/shared.ipa")
                try fm.createDirectory(at: second.deletingLastPathComponent(), withIntermediateDirectories: true)
                try bytes.write(to: second)
                _ = importer.receive(second)
                try await wait { BSCore.calls.count == 2 }
                try fm.removeItem(at: second)
            }
            let ids = BSCore.calls.map(\\.id)
            try JSONEncoder().encode(ids).write(to: savedCalls, options: .atomic)
            try check(Set(ids).count == ids.count, "Separate same-content deliveries shared identity")
            let staged = BSCore.calls[0].file
            if scenario == "commit-before-choice" { try Storage.shared.commit(ids[0]) }
            if scenario == "database-failure" {
                try BSCore.complete(0, error: CocoaError(.persistentStoreSave))
                try await wait { importer.importingCount == 0 }
                try check(fm.fileExists(atPath: staged.path), "Database failure deleted the owned staged archive")
            }
            if scenario == "replacement-inbox" {
                try fm.removeItem(at: source)
                try Data(bytes + Data("replacement".utf8)).write(to: source)
                try BSCore.complete(0)
                try await wait { importer.importingCount == 0 }
                try check(fm.fileExists(atPath: source.path), "Cleanup deleted a replacement at the original Inbox path")
                print("PASS " + scenario); return
            }
            if scenario == "choice-save-failure" {
                BSTabSelection.shared.accepts = false
                try BSCore.complete(0)
                try await wait { importer.importingCount == 0 }
                try check(fm.fileExists(atPath: staged.path), "Failed durable choice acknowledgement deleted the staged archive")
                try check(AutoSignManager.shared.failures > 0, "Choice persistence failure was silent")
            }
            if scenario == "lookup-failure" { try Storage.shared.commit(ids[0]) }
            if scenario == "corrupt-neighbor" {
                let corrupt = root.appendingPathComponent("Support/ExternalImports/00000000-0000-0000-0000-000000000001")
                try fm.createDirectory(at: corrupt, withIntermediateDirectories: true)
                try Data("invalid JSON".utf8).write(to: corrupt.appendingPathComponent("delivery.json"))
            }
            try fm.removeItem(at: source)
            // Exit without calling the pipeline callback: genuine process restart.
            print("PASS seed " + scenario)
        } else {
            let importer = ExternalIPAImport()
            let ids = (try? JSONDecoder().decode([String].self, from: Data(contentsOf: savedCalls))) ?? []
            if scenario == "lookup-failure" { Storage.shared.lookupFails = true }
            importer.recoverInboxImports()
            if scenario == "rejected-replay" {
                try await Task.sleep(nanoseconds: 100_000_000)
                try check(AutoSignManager.shared.failures == 0, "Terminal rejected delivery was replayed into another failure")
                try check(BSCore.calls.isEmpty, "Rejected data reached importer on replay")
                print("PASS replay " + scenario); return
            }
            if scenario == "lookup-failure" {
                try await wait { importer.importingCount == 0 }
                try check(BSCore.calls.isEmpty, "Failed committed-row lookup started a duplicate import")
                try check(AutoSignManager.shared.failures > 0, "Failed reconciliation was silent")
                Storage.shared.lookupFails = false
                importer.recoverInboxImports()
            }
            if scenario == "commit-before-choice" || scenario == "lookup-failure" || scenario == "choice-save-failure" {
                try await wait { BSTabSelection.shared.choices == ids }
                try check(BSCore.calls.isEmpty, "Committed delivery was imported again instead of reconciled by UUID")
            } else {
                let count = scenario == "multiple-deliveries" ? 2 : 1
                try await wait { BSCore.calls.count == count }
                if !ids.isEmpty {
                    try check(Set(BSCore.calls.map(\\.id)) == Set(ids), "Restart changed the stable delivery/import UUID")
                }
                for index in 0..<count { try BSCore.complete(index) }
                try await wait { importer.importingCount == 0 }
                try check(BSTabSelection.shared.choices.count == count, "Each delivery did not get its own pending choice")
                try check(Storage.shared.ids.count == count, "Replay did not commit exactly one row per delivery")
            }
            print("PASS replay " + scenario)
        }
    }
}
`;
const swift = join(temp, 'runtime.swift'), binary = join(temp, 'runtime');
writeFileSync(swift, source + '\n' + fixture);
const build = spawnSync('swiftc', ['-swift-version', '5', '-parse-as-library', swift, '-o', binary], {
  encoding: 'utf8', timeout: 60000,
});
assert.equal(build.status, 0, build.stderr);
for (const scenario of ['staged-restart', 'commit-before-choice', 'database-failure', 'ambiguous-same-name',
                        'fallback-memory', 'multiple-deliveries', 'replacement-inbox', 'lookup-failure', 'choice-save-failure', 'rejected-replay', 'corrupt-neighbor']) {
  test(`durable external import: ${scenario}`, () => {
    const root = mkdtempSync(join(temp, scenario + '-'));
    for (const phase of ['seed', 'replay']) {
      if (phase === 'replay' && ['ambiguous-same-name', 'replacement-inbox'].includes(scenario)) continue;
      const result = spawnSync(binary, [scenario, root, phase], {encoding: 'utf8', timeout: 15000});
      assert.equal(result.status, 0, (result.stdout + result.stderr).slice(0, 3000));
    }
  });
}
