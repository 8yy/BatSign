#!/usr/bin/env python3
"""Execute extracted production admission + journal and outcome readiness methods.

No app build or signing pipeline. Core Data/UIKit/scheduler/keepalive are boundary
stubs; journal serialization, disk writes, admission and duplicate guards are real.
"""
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / 'BatSign/Backend/Observable/AutoSignManager.swift').read_text()
background = (ROOT / 'BatSign/Utilities/BSBackgroundTasks.swift').read_text()


def method(text, needle):
    start = text.index(needle)
    opening = text.index('{', start)
    depth, end = 1, opening + 1
    while depth:
        depth += (text[end] == '{') - (text[end] == '}')
        end += 1
    return text[start:end]


journal = background[background.index('/// Work that was in flight'):background.index('\n@MainActor\nfinal class BSBackgroundTasks')]
# Isolate the production singleton's on-disk home in the test temp directory.
journal = journal.replace('static let shared = BSJobJournal()', '''static var shared = BSJobJournal(
    fileURL: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("journal.json"),
    defaults: UserDefaults(suiteName: "durable-admission-" + UUID().uuidString)!)''')
methods = '\n'.join(method(source, name) for name in (
    'func enqueue(\n', 'func enqueueImported(', 'func enqueueRecovered(',
    'func recoverSigning(', 'private func enqueue(job:', 'func cancelQueued(',
))
# Include private helpers if admission grows one, without substituting its logic.
seen = set()
for name in re.findall(r'\b(_[A-Za-z]\w*)\(', methods):
    if name in seen or name in {'_run', '_resolveApp', '_updateCertificate'}:
        continue
    seen.add(name)
    needle = 'private func ' + name + '('
    if needle in source:
        methods += '\n' + method(source, needle)

swift = r'''
import Foundation
import OSLog
struct Options: Codable, Equatable {
    var appIdentifier: String? = nil
    var appName: String? = nil
    var marker = "defaults"
    var identifiers: [String: String] = [:]
}
final class OptionsManager { static let shared = OptionsManager(); var options = Options() }
final class CertificatePair {}
struct Batch { var id = "batch" }
struct UpdateSigningContext { var targetUUID = "target" }
protocol AppInfoPresentable { var uuid: String? { get }; var identifier: String? { get }; var name: String? { get } }
final class Imported: AppInfoPresentable {
    var uuid: String?; var identifier: String? = "shared.bundle"; var name: String? = "Same Name"
    init(_ uuid: String?) { self.uuid = uuid }
    static func fetchRequest() -> NSFetchRequest<Imported> { NSFetchRequest() }
}
final class Signed: AppInfoPresentable {
    var uuid: String?; var identifier: String? = "shared.bundle"; var name: String? = "Same Name"
    init(_ uuid: String?) { self.uuid = uuid }
}
final class NSFetchRequest<T> { var predicate: NSPredicate? }
final class Context {
    var rows: [Imported] = []
    func fetch(_ request: NSFetchRequest<Imported>) throws -> [Imported] {
        rows.filter { request.predicate?.evaluate(with: ["uuid": $0.uuid ?? ""]) ?? true }
    }
}
final class Storage { static let shared = Storage(); var context = Context() }
extension FileManager {
    func createDirectoryIfNeeded(at url: URL) throws { try createDirectory(at: url, withIntermediateDirectories: true) }
}
enum DownloadManager {
    static let stagingDirectory = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("staging")
    static let legacyStagingDirectory = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("legacy")
}
@MainActor final class BSBackgroundTasks {
    static let shared = BSBackgroundTasks(); var schedules = 0
    func scheduleJobContinuation() { schedules += 1 }
    func reconcileJobContinuation() {}
}
@MainActor final class BSJobKeepAlive {
    static let shared = BSJobKeepAlive(); enum Reason { case job }; var begins = 0
    var onBegin: (() -> Void)?
    func begin(_ reason: Reason) { onBegin?(); begins += 1 }
}
final class BSBulkSign {
    static let shared = BSBulkSign(); var appends = 0
    func noteJobAppended(batch: Batch, appUUID: String, identifier: String?) { appends += 1 }
    func batchForApp(uuid: String) -> Batch? { nil }
    func noteJobFinished(uuid: String, succeeded: Bool) {}
    func itemID(forAnyOf uuid: String) -> String? { nil }
    func markFailed(_ id: String, reason: String) {}
}
''' + journal + r'''
@MainActor final class Harness {
    enum Reason { case autoSign, autoUpdate, renewal }
''' + method(source, 'struct Job: Identifiable') + r'''
    static let handOffLog = Logger(subsystem: "test", category: "admission")
    var queue: [Job] = []; var currentJob: Job?; var _isRunning = false
    var isAutoSignEnabled = true; var contextValid = true; var runs = 0; var lastErrorMessage: String?
    var signed: [Signed] = []
    func _updateCertificate(for context: UpdateSigningContext) -> CertificatePair? { contextValid ? CertificatePair() : nil }
    func _resolveApp(uuid: String) -> (any AppInfoPresentable)? {
        signed.first { $0.uuid == uuid } ?? Storage.shared.context.rows.first { $0.uuid == uuid }
    }
    func _run() async { runs += 1 } // Do not invoke signing or drain the admitted queue.
''' + methods + r'''
    static var failures = 0
    static func check(_ message: String, _ condition: @autoclosure () -> Bool) {
        let passed = condition(); print("\(passed ? "PASS" : "FAIL"): \(message)")
        if !passed { failures += 1 }
    }
    static func reset(_ suffix: String) -> (Harness, URL) {
        let file = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(suffix + ".json")
        BSJobJournal.shared = BSJobJournal(fileURL: file, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        BSJobKeepAlive.shared.begins = 0; BSJobKeepAlive.shared.onBegin = nil
        BSBackgroundTasks.shared.schedules = 0; BSBulkSign.shared.appends = 0
        OptionsManager.shared.options = Options()
        Storage.shared.context.rows = [Imported("import"), Imported("other"), Imported("collision")]
        return (Harness(), file)
    }
    static func run() throws {
        var (h, file) = reset("accepted")
        let options = Options(appIdentifier: "chosen.id", appName: "Chosen", marker: "selected", identifiers: ["old": "new"])
        let icon = Data([1, 2, 3])
        var durableAtHold = false
        BSJobKeepAlive.shared.onBegin = {
            let disk = BSJobJournal(fileURL: file)
            durableAtHold = disk.pending(transferID: "import")?.signingOptions == options
                && disk.pending(transferID: "import")?.signingIconData == icon
        }
        check("explicit imported request accepted", h.enqueueImported(uuid: "import", force: true, options: options, iconData: icon))
        check("exact UUID/options/icon persisted before first hold", durableAtHold)
        let disk = BSJobJournal(fileURL: file)
        check("acceptance survives fresh journal reload before run starts", disk.pending(transferID: "import")?.signingUUID == "import" && disk.pending(transferID: "import")?.signingOptions == options && disk.pending(transferID: "import")?.signingIconData == icon && h.runs == 0)
        check("continuation scheduled at admission", BSBackgroundTasks.shared.schedules == 1)
        check("queued duplicate refuses without extra hold", !h.enqueueImported(uuid: "import", force: true, options: options, iconData: icon) && h.queue.count == 1 && BSJobKeepAlive.shared.begins == 1)

        (h, file) = reset("active")
        h.currentJob = Job(appUUID: "active", reason: .autoSign, appIdentifier: "shared.bundle", appName: "Same Name")
        h._isRunning = true
        check("active signer journal set up", BSJobJournal.shared.record(signing: "active", name: "Same Name"))
        check("second imported job admitted while another job active", h.enqueueImported(uuid: "other", force: true, options: options, iconData: icon))
        let activeDisk = BSJobJournal(fileURL: file)
        check("queued request persists beside active exact owner", activeDisk.pendingJobs.count == 2 && activeDisk.pending(transferID: "active")?.signingUUID == "active" && activeDisk.pending(transferID: "other")?.signingOptions == options)
        check("active job unchanged, queue exactly one", h.currentJob?.appUUID == "active" && h.queue.map(\.appUUID) == ["other"] && h.runs == 0)

        (h, file) = reset("failed")
        BSJobJournal.shared = BSJobJournal(fileURL: file.appendingPathComponent("missing/journal.json"))
        var choice = "import"
        if h.enqueueImported(uuid: choice, batch: Batch(), force: true, options: options, iconData: icon) { choice = "consumed" }
        check("failed real atomic write returns false and keeps choice", choice == "import")
        check("failed write does not mutate queue/current/holds/batch/run flag/scheduler/journal", h.queue.isEmpty && h.currentJob == nil && !h._isRunning && BSJobKeepAlive.shared.begins == 0 && BSBulkSign.shared.appends == 0 && BSBackgroundTasks.shared.schedules == 0 && BSJobJournal.shared.pendingJobs.isEmpty)

        (h, file) = reset("collision")
        check("same UUID transfer owner seeded", BSJobJournal.shared.record(transfer: "collision", url: URL(string: "https://example.invalid/app.ipa")!, bundleID: nil, name: nil))
        check("same UUID transfer collision refuses admission without hold", !h.enqueueImported(uuid: "collision", force: true, options: options) && h.queue.isEmpty && BSJobKeepAlive.shared.begins == 0)
        check("same UUID transfer owner remains intact", BSJobJournal(fileURL: file).pending(transferID: "collision")?.url == "https://example.invalid/app.ipa")
        check("custom signing owner seeded", BSJobJournal.shared.record(signing: "import", name: "Original", signingOptions: options, signingIconData: icon))
        var changed = options; changed.appIdentifier = "different.id"
        check("same UUID different options cannot replace owner", !h.enqueueImported(uuid: "import", force: true, options: changed, iconData: icon) && h.queue.isEmpty)
        check("same UUID different icon cannot replace owner", !h.enqueueImported(uuid: "import", force: true, options: options, iconData: Data([9])) && h.queue.isEmpty)
        check("collision never mutates original snapshot", BSJobJournal(fileURL: file).pending(transferID: "import")?.signingOptions == options && BSJobJournal.shared.pending(transferID: "import")?.signingIconData == icon)
        _ = BSJobJournal.shared.noteAttempt(expectedTransferID: "import", expectedSigningUUID: "import")
        h.recoverSigning(uuid: "import", name: "Original", options: options, iconData: icon)
        h.recoverSigning(uuid: "import", name: "Original", options: options, iconData: icon)
        check("recovery replay enqueues once and retains attempt budget", h.queue.count == 1 && h.queue.first?.options == options && BSJobJournal.shared.pending(transferID: "import")?.attempts == 1)
        h.currentJob = h.queue.removeFirst()
        var retry = h.currentJob!; retry.retryCount = 1
        check("same-current UUID retry remains accepted", h.enqueue(job: retry) && h.queue.count == 1)
        check("retry preserves durable snapshot and attempt budget", BSJobJournal(fileURL: file).pending(transferID: "import")?.attempts == 1 && h.queue.first?.iconData == icon)

        (h, file) = reset("freeze")
        OptionsManager.shared.options = options
        check("fallback options admission accepted", h.enqueueImported(uuid: "import", force: true))
        OptionsManager.shared.options = changed
        check("options frozen in memory and disk before processing", h.queue.first?.options == options && BSJobJournal(fileURL: file).pending(transferID: "import")?.signingOptions == options)
        (h, file) = reset("direct-freeze")
        OptionsManager.shared.options = options
        check("direct retry/job admission freezes nil fallback too", h.enqueue(job: Job(appUUID: "import", reason: .autoSign, appIdentifier: "shared.bundle", appName: nil)))
        OptionsManager.shared.options = changed
        check("direct job queue matches its persisted snapshot", h.queue.first?.options == options && BSJobJournal(fileURL: file).pending(transferID: "import")?.signingOptions == options)

        (h, file) = reset("cancel")
        h.currentJob = Job(appUUID: "active", reason: .autoSign, appIdentifier: "shared.bundle", appName: nil, batch: Batch())
        h._isRunning = true
        _ = BSJobJournal.shared.record(signing: "active", name: nil)
        _ = BSJobJournal.shared.record(transfer: "transfer-neighbor", url: URL(string: "https://example.invalid/neighbor.ipa")!, bundleID: "shared.bundle", name: nil)
        _ = h.enqueueImported(uuid: "import", batch: Batch(), force: true, options: options)
        _ = h.enqueueImported(uuid: "other", batch: Batch(id: "neighbor"), force: true, options: options)
        check("cancel removes only matching queued job", h.cancelQueued(batchID: "batch") == 1 && h.queue.map(\.appUUID) == ["other"])
        let canceledDisk = BSJobJournal(fileURL: file)
        check("cancellation durable reload cannot replay removed job", canceledDisk.pending(transferID: "import") == nil)
        check("cancellation preserves active and unrelated signing/transfer owners", canceledDisk.pending(transferID: "active")?.signingUUID == "active" && canceledDisk.pending(transferID: "other")?.signingUUID == "other" && canceledDisk.pending(transferID: "transfer-neighbor")?.url == "https://example.invalid/neighbor.ipa" && h.currentJob?.appUUID == "active")
        (h, file) = reset("cancel-failed")
        _ = h.enqueueImported(uuid: "import", batch: Batch(), force: true, options: options)
        try FileManager.default.moveItem(at: file, to: file.appendingPathExtension("saved"))
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        check("failed durable cancellation retains queue and owner, reports refusal", h.cancelQueued(batchID: "batch") == 0 && h.queue.map(\.appUUID) == ["import"] && BSJobJournal.shared.pending(transferID: "import")?.signingUUID == "import" && h.lastErrorMessage != nil)
        (h, file) = reset("cancel-collision")
        _ = BSJobJournal.shared.record(transfer: "collision", url: URL(string: "https://example.invalid/collision.ipa")!, bundleID: "shared.bundle", name: nil)
        h.queue = [Job(appUUID: "collision", reason: .autoSign, appIdentifier: "shared.bundle", appName: nil, batch: Batch())]
        check("cancellation never clears a same-key transfer", h.cancelQueued(batchID: "batch") == 1 && BSJobJournal(fileURL: file).pending(transferID: "collision")?.signingUUID == nil && BSJobJournal.shared.pending(transferID: "collision")?.url == "https://example.invalid/collision.ipa")

        (h, file) = reset("legacy")
        check("legacy signing owner seeded without options", BSJobJournal.shared.record(signing: "import", name: "Legacy", signingIconData: icon))
        _ = BSJobJournal.shared.noteAttempt(expectedTransferID: "import", expectedSigningUUID: "import")
        OptionsManager.shared.options = options
        h.recoverSigning(uuid: "import", name: "Legacy", iconData: icon)
        check("legacy nil-options owner upgrades to first frozen snapshot", h.queue.count == 1 && h.queue.first?.options == options && BSJobJournal(fileURL: file).pending(transferID: "import")?.signingOptions == options)
        check("legacy upgrade preserves icon/name/attempts", BSJobJournal(fileURL: file).pending(transferID: "import")?.signingIconData == icon && BSJobJournal.shared.pending(transferID: "import")?.attempts == 1 && BSJobJournal.shared.pending(transferID: "import")?.name == "Legacy")
        check("legacy upgrade cannot change frozen options later", !BSJobJournal.shared.record(signing: "import", name: nil, signingOptions: changed, signingIconData: icon))
        (h, file) = reset("legacy-icon")
        _ = BSJobJournal.shared.record(signing: "import", name: "Legacy", signingIconData: icon)
        check("legacy nil-options upgrade rejects different icon", !h.enqueueImported(uuid: "import", force: true, options: options, iconData: Data([9])) && h.queue.isEmpty && BSJobJournal.shared.pending(transferID: "import")?.signingOptions == nil)
        (h, file) = reset("legacy-failed-upgrade")
        _ = BSJobJournal.shared.record(signing: "import", name: "Legacy", signingIconData: icon)
        let moved = file.appendingPathExtension("saved")
        try FileManager.default.moveItem(at: file, to: moved)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        check("failed legacy snapshot upgrade refuses without mutation", !h.enqueueImported(uuid: "import", force: true, options: options, iconData: icon) && h.queue.isEmpty && BSJobKeepAlive.shared.begins == 0 && BSJobJournal.shared.pending(transferID: "import")?.signingOptions == nil)

        (h, file) = reset("signed")
        let signed = Signed("signed"); h.signed = [signed]
        check("signed UUID renewal admission stays supported", h.enqueue(app: signed, reason: .renewal, options: options, force: true))
        check("signed UUID has durable recovery snapshot", BSJobJournal(fileURL: file).pending(transferID: "signed")?.signingUUID == "signed")
        (h, file) = reset("guards")
        h.isAutoSignEnabled = false
        check("automatic work remains disabled without force", !h.enqueueImported(uuid: "import") && h.queue.isEmpty)
        check("user Proceed force still admits with automatic signing off", h.enqueueImported(uuid: "import", force: true, options: options))
        (h, file) = reset("updates")
        check("context-free update still refused", !h.enqueueImported(uuid: "import", reason: .autoUpdate, force: true))
        h.currentJob = Job(appUUID: "active", reason: .autoSign, appIdentifier: nil, appName: nil); h._isRunning = true
        check("existing valid update admission behind active work unchanged", h.enqueueImported(uuid: "import", reason: .autoUpdate, force: true, updateContext: UpdateSigningContext()))
        check("unsupported update recovery not broadened to context-free journal", BSJobJournal.shared.pendingJobs.isEmpty)
    }
}
@MainActor final class BSTabSelection { static let shared = BSTabSelection(); var isImportPresentationReady = false }
@MainActor final class UIApplication {
    enum State { case active, inactive, background }
    static let shared = UIApplication(); var applicationState = State.active
    static var presenter = Presenter()
    static func topViewController() -> Presenter? { presenter }
}
@MainActor final class Presenter {
    struct View { var window: Bool? = true }
    var view = View(); var presentedViewController: UIAlertController?; var presentations = 0
    func present(_ alert: UIAlertController, animated: Bool, completion: () -> Void) {
        presentations += 1; presentedViewController = alert; completion()
    }
}
@MainActor final class UIAlertAction {
    enum Style { case cancel }
    init(title: String, style: Style, handler: @escaping (UIAlertAction) -> Void) {}
}
@MainActor final class UIAlertController {
    enum Style { case alert }
    init(title: String, message: String, preferredStyle: Style) {}
    func addAction(_ action: UIAlertAction) {}
}
@MainActor final class OutcomeHarness {
    struct InstallOutcome: Identifiable { let id = UUID(); let title: String; let message: String; let isFailure: Bool }
    static let handOffLog = Logger(subsystem: "test", category: "outcome")
    var pendingOutcomes: [InstallOutcome] = []; var _shownOutcomes: [InstallOutcome] = []
''' + method(source, 'private var canPresentAlert:') + '\n' + method(source, 'func presentPendingInstallOutcomeIfPossible()') + r'''
    static func run() {
        for failure in [false, true] {
            let h = OutcomeHarness()
            h.pendingOutcomes = [InstallOutcome(title: "Result", message: "News", isFailure: failure)]
            UIApplication.presenter = Presenter(); UIApplication.shared.applicationState = .active
            BSTabSelection.shared.isImportPresentationReady = false
            h.presentPendingInstallOutcomeIfPossible()
            Harness.check("\(failure ? "failure" : "success") outcome cannot overlay biometric lock", UIApplication.presenter.presentations == 0 && h._shownOutcomes.isEmpty && h.pendingOutcomes.count == 1)
            BSTabSelection.shared.isImportPresentationReady = true
            h.presentPendingInstallOutcomeIfPossible(); h.presentPendingInstallOutcomeIfPossible()
            Harness.check("unlock retry presents pending outcome once", UIApplication.presenter.presentations == 1 && h._shownOutcomes.count == 1)
        }
        let h = OutcomeHarness(); h.pendingOutcomes = [InstallOutcome(title: "Result", message: "News", isFailure: false)]
        UIApplication.presenter = Presenter(); UIApplication.shared.applicationState = .inactive
        BSTabSelection.shared.isImportPresentationReady = true
        h.presentPendingInstallOutcomeIfPossible()
        Harness.check("readiness does not bypass inactive foreground guard", UIApplication.presenter.presentations == 0 && h.pendingOutcomes.count == 1)
    }
}
@main struct Main {
    static func main() async throws {
        try Harness.run(); OutcomeHarness.run()
        if Harness.failures > 0 { exit(1) }
    }
}
'''
with tempfile.TemporaryDirectory(prefix='durable-signing-admission-') as directory:
    work = Path(directory)
    harness = work / 'Harness.swift'
    harness.write_text(swift)
    subprocess.run(['xcrun', 'swiftc', '-parse-as-library', str(harness), '-o', str(work / 'tests')], check=True, timeout=90)
    subprocess.run([str(work / 'tests'), directory], check=True, timeout=20)
