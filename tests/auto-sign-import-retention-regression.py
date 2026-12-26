#!/usr/bin/env python3
"""Execute production foreground cleanup against disposable imported directories.

Only iOS/persistence/lifecycle dependencies are replaced; cleanup, foreground
ordering and queue ownership checks are extracted unchanged from the manager.
No app build, signing operation, device or existing library is involved.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "BatSign/Backend/Observable/AutoSignManager.swift").read_text()


def method(signature):
    start = SOURCE.index(signature)
    opening = SOURCE.index("{", start)
    depth, end = 1, opening + 1
    while depth:
        depth += (SOURCE[end] == "{") - (SOURCE[end] == "}")
        end += 1
    return SOURCE[start:end]


production = "\n".join(method(signature) for signature in (
    "func handleForeground()", "func retireRedundantImports()", "func isBusy(",
))
# OSLog privacy interpolation is unavailable in the lightweight logger boundary.
production = production.replace(", privacy: .public", "")
swift = r'''
import Foundation

class Record {
    let uuid: String?
    let identifier: String? = "same.bundle.id"
    let name: String? = "Same Name"
    let version: String? = "1.0"
    let directory: URL
    init(_ uuid: String, _ directory: URL) {
        self.uuid = uuid
        self.directory = directory
    }
}
final class Imported: Record {
    static func fetchRequest() -> Int { 0 }
}
final class Signed: Record {}
final class Context {
    var imported: [Imported] = []
    func fetch(_ request: Int) throws -> [Imported] { imported }
}
final class Storage {
    static let shared = Storage()
    let context = Context()
    var deleted: [String] = []
    func deleteApp(for app: Imported) {
        deleted.append(app.uuid!)
        context.imported.removeAll { $0.uuid == app.uuid }
        try! FileManager.default.removeItem(at: app.directory)
    }
}
struct Logger { func notice(_ message: String) {} }
final class BSInstallWatcher {
    static let shared = BSInstallWatcher()
    var rechecks = 0
    var reconciliations = 0
    func recheck() { rechecks += 1 }
    func reconcile() { reconciliations += 1 }
}
final class BSBulkSign {
    static let shared = BSBulkSign()
    var reconciliations = 0
    func reconcileTransfers() { reconciliations += 1 }
}
@MainActor final class Harness {
    struct Job { let appUUID: String }
    static let handOffLog = Logger()
    var queue: [Job] = [Job(appUUID: "queued")]
    var currentJob: Job? = Job(appUUID: "current")
    var signed: [Signed] = []
    var presentations = 0
    var refreshes = 0
    func _signedApps() -> [Signed] { signed }
    func presentPendingInstallOutcomeIfPossible() { presentations += 1 }
    func refreshLiveCardForTransfers() { refreshes += 1 }
''' + production + r'''
}
@main struct Main {
    @MainActor static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let defaults = UserDefaults.standard
        let preference = "BatSign.autoDeleteOldVersions"
        defer { defaults.removeVolatileDomain(forName: UserDefaults.argumentDomain) }
        var failures = 0
        func check(_ message: String, _ condition: Bool) {
            print("\(condition ? "PASS" : "FAIL"): \(message)")
            if !condition { failures += 1 }
        }
        for autoDelete in [true, false] {
            defaults.setVolatileDomain([preference: autoDelete], forName: UserDefaults.argumentDomain)
            let h = Harness()
            Storage.shared.deleted = []
            let caseRoot = root.appendingPathComponent(autoDelete ? "enabled" : "disabled")
            // Matching metadata proves neither ownership nor a completed job:
            // choice/tray/recovery sources are deliberately outside isBusy().
            let owners = ["pending-choice", "collected-tray", "recovery-owned",
                          "queued", "current", "unclaimed-import", "clone-source"]
            Storage.shared.context.imported = try owners.map { owner in
                let directory = caseRoot.appendingPathComponent("Imported/\(owner)")
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try Data(owner.utf8).write(to: directory.appendingPathComponent("source.ipa"))
                return Imported(owner, directory)
            }
            let signedDirectory = caseRoot.appendingPathComponent("Signed/existing-peer")
            try FileManager.default.createDirectory(at: signedDirectory, withIntermediateDirectories: true)
            h.signed = [Signed("existing-peer", signedDirectory)]
            check("fixture has identical signed/imported metadata", Storage.shared.context.imported.allSatisfy {
                $0.identifier == h.signed[0].identifier && $0.name == h.signed[0].name && $0.version == h.signed[0].version
            })
            check("choice/tray/recovery imports are not protected by queue-only isBusy", !h.isBusy("pending-choice") && !h.isBusy("collected-tray") && !h.isBusy("recovery-owned"))
            let originals = Storage.shared.context.imported
            h.handleForeground()
            h.handleForeground()
            h.retireRedundantImports()
            for app in originals {
                let payload = try? Data(contentsOf: app.directory.appendingPathComponent("source.ipa"))
                check("\(app.uuid!) survives repeated foreground/direct cleanup (auto-delete \(autoDelete))",
                      Storage.shared.context.imported.contains { $0 === app } && payload == Data(app.uuid!.utf8))
            }
            check("no metadata-matched import was deleted (auto-delete \(autoDelete))", Storage.shared.deleted.isEmpty)
            check("signed peer remains intact", FileManager.default.fileExists(atPath: signedDirectory.path))
            check("foreground still presents outcomes and refreshes transfer cards", h.presentations == 2 && h.refreshes == 2)
        }
        check("foreground still rechecks/reconciles installs and bulk transfers",
              BSInstallWatcher.shared.rechecks == 4 && BSInstallWatcher.shared.reconciliations == 4 && BSBulkSign.shared.reconciliations == 4)
        if failures > 0 { exit(1) }
    }
}
'''
with tempfile.TemporaryDirectory(prefix="auto-sign-import-retention-") as temp:
    path = Path(temp)
    harness = path / "Harness.swift"
    harness.write_text(swift)
    executable = path / "tests"
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", str(harness), "-o", str(executable)],
                   check=True, timeout=90)
    result = subprocess.run([str(executable), str(path / "fixtures")], timeout=20)
    raise SystemExit(result.returncode)
