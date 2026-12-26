#!/usr/bin/env python3
"""Execute the production recovery coordinator with iOS services replaced at its boundary."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / 'BatSign/Utilities/BSBackgroundTasks.swift').read_text()
continuation = source[source.index('private func _handleContinuation'):source.index('// MARK: - Recovery')]
assert 'pendingJobs' in continuation, 'continuation must inspect the full journal'
assert '|| completion.isExpired' not in continuation, 'expiration must never make pending work successful'
source = source.replace('import UIKit\n', '').replace('import BackgroundTasks\n', '')
source = source.replace('static let shared = BSJobJournal()', '''static let shared = BSJobJournal(
    fileURL: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("journal.json"),
    defaults: UserDefaults(suiteName: "batsign-recovery-" + UUID().uuidString)!
)''')
source = source.replace('private func resume(reason:', 'func resume(reason:')
source = source.replace('private final class ProcessingCompletion:', 'final class ProcessingCompletion:')
# Compile the real Options persistence contract and its dependency, as the
# journal harness does; a stand-in Options would miss snapshot/decode regressions.
models = (ROOT / 'BatSign/Backend/Observable/TweakLibraryModels.swift').read_text()
configuration = 'struct TweakInjectionConfiguration:' + models.split('struct TweakInjectionConfiguration:', 1)[1].split('struct TweakLibraryComponent:', 1)[0]
stubs = r'''
extension String { static func localized(_ value: String) -> String { value } }
extension FileManager {
    func createDirectoryIfNeeded(at url: URL) throws {
        try createDirectory(at: url, withIntermediateDirectories: true)
    }
}
class BGTask {
    var results: [Bool] = []
    func setTaskCompleted(success: Bool) { results.append(success) }
}
final class BGProcessingTask: BGTask {
    var expirationHandler: (() -> Void)?
}
final class BGProcessingTaskRequest {
    init(identifier: String) {}
    var requiresNetworkConnectivity = false
    var requiresExternalPower = false
    var earliestBeginDate: Date?
}
final class BGTaskScheduler {
    static let shared = BGTaskScheduler()
    func register(forTaskWithIdentifier: String, using: Any?, launchHandler: @escaping (BGTask) -> Void) -> Bool { true }
    func cancel(taskRequestWithIdentifier: String) {}
    func submit(_ request: BGProcessingTaskRequest) throws {}
}
@MainActor final class BSJobKeepAlive {
    static let shared = BSJobKeepAlive()
    var isHolding = false
}
final class Download {
    let id: String
    let url: URL
    var bundleID: String? = nil
    var liveID: String { id }
    var cardName: String { id }
    init(_ id: String, _ url: String) { self.id = id; self.url = URL(string: url)! }
}
@MainActor final class DownloadManager {
    static let shared = DownloadManager()
    nonisolated static let stagingDirectory = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("staging")
    nonisolated static let legacyStagingDirectory = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("legacy")
    var downloads: [Download] = []
    var starts: [String] = []
    var startRequests: [(id: String, url: URL, bundleID: String?, name: String?, options: Options?, iconData: Data?, artworkURL: URL?)] = []
    var onAdopt: (() async -> Void)?
    func adoptRunningTransfers() async { if let onAdopt { await onAdopt() } }
    func startDownload(from url: URL, id: String, bundleID: String?, displayName: String?, signingOptions: Options? = nil, signingIconData: Data? = nil, artworkURL: URL? = nil) -> Download {
        starts.append(id)
        startRequests.append((id, url, bundleID, displayName, signingOptions, signingIconData, artworkURL))
        let download = Download(id, url.absoluteString)
        downloads.append(download)
        return download
    }
}
@MainActor final class AutoSignManager {
    static let shared = AutoSignManager()
    var busy: Set<String> = []
    var recovered: [String] = []
    var recoveryRequests: [(uuid: String, name: String?, options: Options?, iconData: Data?)] = []
    var acceptsSigning = true
    var failures: [String] = []
    func isBusy(_ uuid: String) -> Bool { busy.contains(uuid) }
    func recoverSigning(uuid: String, name: String?, options: Options? = nil, iconData: Data? = nil) {
        recovered.append(uuid)
        recoveryRequests.append((uuid, name, options, iconData))
        if acceptsSigning { busy.insert(uuid) }
    }
    func announceDownloadFailed(name: String, identifier: String, message: String) { failures.append(identifier) }
    func announceDownloadFinished(name: String) {}
}
enum CompressionMode { case stored; var label: String { "stored" } }
@MainActor enum LiveStatus {
    enum Phase { case signing }
    static func begin(appID: String, appName: String, detail: String, bundleID: String?, mode: String) {}
    static func finish(success: Bool, appName: String, detail: String, appID: String) {}
    static func update(phase: Phase, appName: String, progress: Double, detail: String, progressKnown: Bool, force: Bool, appID: String, mode: String) {}
}
@MainActor enum BSCore {
    static var imports: [String] = []
    static var completions: [String: (Error?) -> Void] = [:]
    static func handlePackageFile(_ url: URL, transferID: String?, completion: @escaping (Error?) -> Void) {
        imports.append(transferID!)
        completions[transferID!] = completion
    }
}
'''
checks = r'''
@main struct Main {
    @MainActor static func main() async throws {
        let task = BGProcessingTask()
        let completion = BSBackgroundTasks.ProcessingCompletion(task)
        completion.expire()
        completion.complete(success: true)
        precondition(task.results == [false], "expired task completed successfully or more than once")
        print("PASS expiration is terminal failure exactly once")
        let journal = BSJobJournal.shared
        let manager = DownloadManager.shared
        func record(_ id: String, attempts: Int = 0) {
            journal.record(transfer: id, url: URL(string: "https://example.invalid/shared.ipa")!, bundleID: nil, name: id)
            for _ in 0..<attempts { _ = journal.noteAttempt(expectedTransferID: id, expectedSigningUUID: nil) }
        }
        func reset() {
            for job in journal.pendingJobs.values { journal.clearIf(owner: job, reason: "test reset") }
            manager.downloads = []; manager.starts = []; manager.startRequests = []; manager.onAdopt = nil
            AutoSignManager.shared.failures = []; AutoSignManager.shared.busy = []; AutoSignManager.shared.recovered = []
            AutoSignManager.shared.recoveryRequests = []; AutoSignManager.shared.acceptsSigning = true
            BSCore.imports = []; BSCore.completions = [:]
        }
        reset()
        record("z"); record("a"); record("m")
        await BSBackgroundTasks().resume(reason: "test")
        precondition(manager.starts == ["a", "m", "z"], "recovery must visit all owners in deterministic order, even with identical URLs")
        print("PASS deterministic multi-job snapshot and same-URL ownership")
        reset()
        var options = Options.defaultOptions
        options.appName = "Frozen customization"
        options.appIdentifier = "test.recovery.snapshot"
        options.ppqString = "recovery-snapshot"
        options.injectionFileConfigurations = ["fixture.dylib": TweakInjectionConfiguration(
            useCustomSettings: true, injectPath: .executable_path, injectFolder: .frameworks,
            injectIntoExtensions: true, extensionTargetBundleIdentifiers: ["test.extension"]
        )]
        let expectedOptions = options
        let icon = Data([0, 1, 127, 255])
        let artwork = URL(string: "https://example.invalid/catalog-artwork.png")!
        let packageURL = URL(string: "https://example.invalid/customized.ipa")!
        // Exercise independent optional fields, not just all-nil/all-present.
        // No optional payload may be manufactured, dropped or cross-contaminated.
        for mask in 0..<8 {
            let id = "custom-transfer-\(mask)"
            precondition(journal.record(transfer: id, url: packageURL, bundleID: "bundle.\(mask)", name: id,
                signingOptions: mask & 1 != 0 ? expectedOptions : nil,
                signingIconData: mask & 2 != 0 ? icon : nil,
                artworkURL: mask & 4 != 0 ? artwork : nil))
        }
        for mask in 0..<4 {
            let id = "custom-signing-\(mask)"
            precondition(journal.record(signing: id, name: id,
                signingOptions: mask & 1 != 0 ? expectedOptions : nil,
                signingIconData: mask & 2 != 0 ? icon : nil))
        }
        options.appName = "Changed after admission"
        // A package reclaimed between runs follows the same refetch boundary.
        try FileManager.default.createDirectoryIfNeeded(at: DownloadManager.stagingDirectory)
        journal.stage(transfer: "custom-transfer-7", package: DownloadManager.stagingDirectory.appendingPathComponent("missing.ipa"))
        let persisted = BSJobJournal(
            fileURL: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("journal.json"),
            defaults: UserDefaults(suiteName: "recovery-snapshot-reload-" + UUID().uuidString)!
        )
        precondition(persisted.pendingJobs.count == 12, "customized jobs must survive a journal reload")
        await BSBackgroundTasks().resume(reason: "optional snapshots and artwork")
        precondition(manager.startRequests.count == 8 && AutoSignManager.shared.recoveryRequests.count == 4)
        for mask in 0..<8 {
            let id = "custom-transfer-\(mask)"
            let request = manager.startRequests.first { $0.id == id }!
            let pending = journal.pending(transferID: id)!
            let reloaded = persisted.pending(transferID: id)!
            precondition(request.url == packageURL && request.bundleID == "bundle.\(mask)" && request.name == id)
            precondition(request.options == (mask & 1 != 0 ? expectedOptions : nil), "refetch changed optional signing snapshot")
            precondition(request.iconData == (mask & 2 != 0 ? icon : nil), "refetch changed optional signing icon")
            precondition(request.artworkURL == (mask & 4 != 0 ? artwork : nil), "refetch dropped or fabricated catalog artwork")
            precondition(request.options == reloaded.signingOptions && request.iconData == reloaded.signingIconData && request.artworkURL == reloaded.artworkURL)
            precondition(pending.attempts == 1 && pending.signingOptions == reloaded.signingOptions && pending.signingIconData == reloaded.signingIconData && pending.artworkURL == reloaded.artworkURL,
                "recovery must advance attempts without rewriting payloads")
        }
        for mask in 0..<4 {
            let id = "custom-signing-\(mask)"
            let request = AutoSignManager.shared.recoveryRequests.first { $0.uuid == id }!
            precondition(request.name == id && request.options == (mask & 1 != 0 ? expectedOptions : nil))
            precondition(request.iconData == (mask & 2 != 0 ? icon : nil), "signing recovery changed optional icon")
            precondition(request.options == persisted.pending(transferID: id)?.signingOptions)
            precondition(journal.pending(transferID: id)?.attempts == 1)
        }
        print("PASS all 8 refetch and 4 signing optional snapshot/icon/artwork combinations survive persistence and forwarding")
        reset()
        record("capped", attempts: 2); record("fresh"); record("live", attempts: 2)
        manager.downloads = [Download("live", "https://example.invalid/shared.ipa")]
        let scheduler = BSBackgroundTasks()
        manager.onAdopt = { await scheduler.resume(reason: "concurrent") }
        await scheduler.resume(reason: "caps")
        precondition(manager.starts == ["fresh"], "exhausted/live owners must not restart")
        precondition(journal.pending(transferID: "capped") == nil)
        precondition(journal.pending(transferID: "live")?.attempts == 2, "live owner consumed attempts or was evicted")
        precondition(AutoSignManager.shared.failures == ["capped"])
        await scheduler.resume(reason: "again")
        precondition(journal.pending(transferID: "fresh")?.attempts == 1, "same-process resume consumed retry budget")
        print("PASS independent caps, active owner preservation, concurrent and repeated resume")
        reset()
        record("removed"); record("kept")
        manager.onAdopt = {
            journal.clearIf(transferID: "removed")
            record("new")
        }
        await BSBackgroundTasks().resume(reason: "snapshot mutation")
        precondition(manager.starts == ["kept"], "resume dispatched a removed owner or work outside its snapshot")
        print("PASS snapshot mutation revalidates exact owners")
        reset()
        precondition(journal.record(signing: "sign", name: "sign"))
        AutoSignManager.shared.busy.insert("sign")
        await BSBackgroundTasks().resume(reason: "busy")
        precondition(journal.pending(transferID: "sign")?.attempts == 0)
        precondition(AutoSignManager.shared.recovered.isEmpty)
        AutoSignManager.shared.busy.remove("sign")
        let signingScheduler = BSBackgroundTasks()
        await signingScheduler.resume(reason: "sign")
        await signingScheduler.resume(reason: "sign again")
        precondition(AutoSignManager.shared.recovered == ["sign"])
        print("PASS queued signing is not duplicated")
        reset()
        precondition(journal.record(signing: "refused", name: "refused"))
        AutoSignManager.shared.acceptsSigning = false
        let refusedScheduler = BSBackgroundTasks()
        await refusedScheduler.resume(reason: "refused first")
        await refusedScheduler.resume(reason: "refused second")
        await refusedScheduler.resume(reason: "refused capped")
        precondition(AutoSignManager.shared.recovered == ["refused", "refused"])
        precondition(journal.pendingJobs.isEmpty, "refused signing stuck in-flight forever")
        AutoSignManager.shared.acceptsSigning = true
        print("PASS refused signing releases dispatch and reaches bounded retirement")
        reset()
        try FileManager.default.createDirectoryIfNeeded(at: DownloadManager.stagingDirectory)
        let package = DownloadManager.stagingDirectory.appendingPathComponent("a.ipa")
        try Data([1]).write(to: package)
        record("a"); record("b")
        journal.stage(transfer: "a", package: package)
        let importer = BSBackgroundTasks()
        await importer.resume(reason: "import")
        await importer.resume(reason: "import again")
        precondition(BSCore.imports == ["a"], "asynchronous staged import dispatched twice")
        BSCore.completions["a"]?(NSError(domain: "test", code: 1))
        precondition(journal.pending(transferID: "a") == nil)
        precondition(journal.pending(transferID: "b") != nil, "import callback cleared other owner")
        record("a")
        await importer.resume(reason: "replacement")
        precondition(manager.starts == ["b", "a"], "completed import retained in-flight ownership forever")
        print("PASS per-job import flight and callback ownership/release")
        reset()
        try Data([1]).write(to: package)
        record("a"); record("b")
        journal.stage(transfer: "a", package: package)
        let successImporter = BSBackgroundTasks()
        await successImporter.resume(reason: "successful import")
        journal.clearIf(transferID: "a") // production importer retires its owner before callback
        BSCore.completions["a"]?(nil)
        precondition(journal.pending(transferID: "b") != nil, "successful callback retired unrelated owner")
        record("a")
        await successImporter.resume(reason: "after success")
        precondition(manager.starts == ["b", "a"], "successful callback did not release flight")
        print("PASS successful staged callback leaves other owners and releases flight")
        reset()
    }
}
'''
with tempfile.TemporaryDirectory(prefix='batsign-recovery-') as directory:
    path = Path(directory)
    (path / 'Harness.swift').write_text(source + configuration + stubs + checks)
    subprocess.run(['xcrun', 'swiftc', '-parse-as-library', str(ROOT / 'BatSign/Backend/Options/SigningOptions.swift'), str(path / 'Harness.swift'), '-o', str(path / 'tests')], check=True, timeout=60)
    subprocess.run([str(path / 'tests'), directory], check=True, timeout=30)
