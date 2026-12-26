#!/usr/bin/env python3
"""Compile/execute AutoSignManager's real processing and retirement methods.

Only unavailable iOS/persistence/pipeline dependencies are replaced. Selection,
callback capture, failure handling and destructive retirement remain production
Swift. No app build, signing algorithm, device or user files are involved.
"""
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / "BatSign/Backend/Observable/AutoSignManager.swift").read_text()
core = (ROOT / "BatSign/Utilities/BSCore.swift").read_text()
handler = (ROOT / "BatSign/Utilities/Handlers/SigningHandler.swift").read_text()


def method(text, name):
    start = text.index(name)
    opening = text.index("{", start)
    depth, end = 1, opening + 1
    while depth:
        depth += (text[end] == "{") - (text[end] == "}")
        end += 1
    return text[start:end]


assert re.search(r'onSigned:\s*\(@MainActor \(String\) -> Void\)\?', core)
assert 'let signedAppID = handler.signedAppID' in core
assert core.index('onSigned?(signedAppID)') < core.index('completion(nil)', core.index('onSigned?(signedAppID)'))
assert 'var signedAppID: String { _uuid }' in handler
assert 'uuid: self._uuid' in handler
print('PASS: callback contract returns the persisted SigningHandler UUID', flush=True)

production = [method(source, name) for name in (
    'private func _process(', 'private func _retireBuilds(', 'func recoverSigning(', 'func enqueue(\n', 'func enqueueRecovered(', 'func cloneApp(',
)]
# Include any new private helpers called by the extracted production methods.
pending = list(production)
seen = {'_process', '_retireBuilds'}
while pending:
    body = pending.pop()
    for name in re.findall(r'\b(_[A-Za-z]\w*)\(', body):
        if name in seen:
            continue
        seen.add(name)
        if name in {'_resolveApp', '_updateCertificate', '_certificate', '_cardDetail',
                    '_attemptSilentInstall', '_signedApps', '_discardFiles'}:
            continue
        needle = f'private func {name}('
        if needle in source:
            extracted = method(source, needle)
            production.append(extracted)
            pending.append(extracted)

swift = r'''
import Foundation
struct Options: Equatable {
    enum SigningOption { case `default`, adhoc }
    var appIdentifier: String? = nil
    var appName: String? = nil
    var signingOption: SigningOption = .default
    var marker = "default"
    var post_deleteAppAfterSigned = false
}
final class CertificatePair { var ppQCheck = false }
struct Batch {}
struct UpdateSigningContext {
    let targetUUID: String
    var signingOptions = Options()
}
protocol AppInfoPresentable {
    var uuid: String? { get }; var identifier: String? { get }
    var name: String? { get }; var version: String? { get }
    var date: Date? { get }; var isSigned: Bool { get }
}
class Record: AppInfoPresentable {
    var uuid: String?; var identifier: String?; var name: String?
    var version: String? = "1"; var date: Date?; var isSigned: Bool { false }
    init(_ uuid: String?, _ identifier: String?, _ name: String? = "Shared Name", _ date: Date? = Date()) {
        self.uuid = uuid; self.identifier = identifier; self.name = name; self.date = date
    }
}
final class Imported: Record {}
final class Signed: Record {
    override var isSigned: Bool { true }
    static func fetchRequest() -> NSFetchRequest<Signed> { NSFetchRequest() }
}
// Linux Foundation cannot evaluate Core Data format predicates; macOS can.
final class NSFetchRequest<T> {
    var predicate: NSPredicate?
    var fetchLimit = 0
}
final class Context {
    var rows: [Signed] = []
    var requests = 0
    func fetch(_ request: NSFetchRequest<Signed>) throws -> [Signed] {
        requests += 1
        let rows = rows.filter { request.predicate?.evaluate(with: ["uuid": $0.uuid ?? ""]) ?? true }
        return request.fetchLimit > 0 ? Array(rows.prefix(request.fetchLimit)) : rows
    }
}
final class Storage {
    static let shared = Storage()
    let context = Context()
    var deleted: [String] = []
    func getCertificate(from app: any AppInfoPresentable) -> CertificatePair? { CertificatePair() }
    func deleteApp(for app: any AppInfoPresentable) {
        if let id = app.uuid { deleted.append(id) }
    }
}
final class OptionsManager { static let shared = OptionsManager(); var options = Options() }
final class UIImage { init?(data: Data) {} }
enum SigningHandler {
    struct Stage { var detail: String { "stage" } }
}
enum BSCore {
    struct Attempt { var id: String?; var error: Error? = nil; var row: Signed? = nil }
    static var attempts: [Attempt] = []
    @MainActor static func signPackageFile(_ app: any AppInfoPresentable, using options: Options,
        icon: UIImage?, certificate: CertificatePair?,
        onStage: (@Sendable (SigningHandler.Stage) -> Void)? = nil,
        onSigned: (@MainActor (String) -> Void)? = nil,
        completion: @escaping (Error?) -> Void) {
        let attempt = attempts.removeFirst()
        if let row = attempt.row { Storage.shared.context.rows.append(row) }
        if let id = attempt.id { onSigned?(id) }
        completion(attempt.error)
    }
}
enum DownloadActivityAttributes { struct ContentState { enum Phase { case updating, signing } } }
enum LiveStatus {
    static var failures = 0
    static func finish(success: Bool, appName: String, detail: String, appID: String?) { if !success { failures += 1 } }
    static func noteRunCurrent(_ id: String) {}
    static func ensure(appID: String, appName: String, phase: DownloadActivityAttributes.ContentState.Phase,
                       detail: String, mode: String, queued: Int?, runIndex: Int?, runTotal: Int?) {}
    static func update(phase: DownloadActivityAttributes.ContentState.Phase, appName: String, progress: Double,
                       detail: String, progressKnown: Bool, force: Bool = false, appID: String?, mode: String = "") {}
    static func addAlias(_ alias: String, for original: String) {}
}
extension Batch { var remaining: Int? { nil }; var index: Int? { nil }; var total: Int? { nil } }
final class BSJobJournal {
    static let shared = BSJobJournal()
    struct Pending { var signingUUID: String? }
    var pending: Pending? = nil
    func clearIf(owner: Pending, reason: String) {}
    var options: Options?
    var icon: Data?
    func record(signing: String, name: String?, signingOptions: Options? = nil, signingIconData: Data? = nil) -> Bool {
        options = signingOptions; icon = signingIconData; return false
    }
}
final class BSBackgroundTasks { static let shared = BSBackgroundTasks(); func scheduleJobContinuation() {} }
final class BSBulkSign {
    static let shared = BSBulkSign()
    func batchForApp(uuid: String) -> Batch? { nil }
    func noteJobFinished(uuid: String, succeeded: Bool) {}
    func itemID(forAnyOf uuid: String) -> String? { nil }
    func markFailed(_ id: String, reason: String) {}
}
struct TestLogger {
    func notice(_ message: String) {}
}
final class AutoUpdateManager {
    static let shared = AutoUpdateManager()
    func notify(title: String, body: String, identifier: String) {}
    func updateBadgeFromState() {}
}
final class ActivityLog {
    static let shared = ActivityLog()
    enum Kind { case failed, renewed, updated }
    func log(_ kind: Kind, app: String, detail: String? = nil) {}
}
@MainActor final class Harness {
    enum Reason { case autoSign, autoUpdate, renewal }
    struct Job {
        var appUUID: String; var reason: Reason = .autoSign
        var appIdentifier: String?; var appName: String? = "Shared Name"
        var certificate: CertificatePair? = CertificatePair()
        var options: Options? = nil; var iconData: Data? = nil
        var updateContext: UpdateSigningContext? = nil; var batch: Batch? = nil
        var retryCount = 0
    }
    static let handOffLog = TestLogger()
    static var installMode: String { "test" }
    var _lastJobOutcome = false
    var lastErrorMessage: String?
    var _autoDeleteOldVersions = true
    var sourceApp: any AppInfoPresentable = Imported("source", "original.id")
    var installs: [String] = []
    var discarded: [String] = []
    var retries: [Job] = []
    func _resolveApp(uuid: String) -> (any AppInfoPresentable)? {
        if sourceApp.uuid == uuid { return sourceApp }
        return Storage.shared.context.rows.first { $0.uuid == uuid }
    }
    func _signedApps() -> [Signed] { Storage.shared.context.rows }
    func _updateCertificate(for context: UpdateSigningContext) -> CertificatePair? { CertificatePair() }
    func _certificate(for app: any AppInfoPresentable, options: Options) -> CertificatePair? { CertificatePair() }
    func _cardDetail(_ value: String, _ batch: Batch?) -> String { value }
    func _attemptSilentInstall(_ app: Signed, batch: Batch?) async -> Bool {
        installs.append(app.uuid ?? "nil"); return true
    }
    func _discardFiles(of app: any AppInfoPresentable) async { discarded.append(app.uuid ?? "nil") }
    var isAutoSignEnabled = true
    var recoveredOptions: Options? { retries.last?.options }
    var recoveredIcon: Data? { retries.last?.iconData }
    var acceptsJob = true
    var announcements = 0
    func enqueue(job: Job) -> Bool { if !acceptsJob { return false }; retries.append(job); return true }
    func announceInstallFailed(name: String, identifier: String, message: String) { announcements += 1 }
    func announce(title: String, body: String, identifier: String, isFailure: Bool) { announcements += 1 }
''' + '\n'.join(production) + r'''
    static var failures = 0
    static func check(_ name: String, _ condition: Bool) {
        print("\(condition ? "PASS" : "FAIL"): \(name)")
        if !condition { failures += 1 }
    }
    static func fresh(_ rows: [Signed] = []) -> Harness {
        Storage.shared.context.rows = rows; Storage.shared.deleted = []
        Storage.shared.context.requests = 0; OptionsManager.shared.options = Options()
        BSCore.attempts = []; LiveStatus.failures = 0
        return Harness()
    }
    static func run() async {
        let own = Signed("own", "original.id", "Shared Name", Date(timeIntervalSince1970: 1))
        let unrelated = Signed("unrelated", "other.id", "Shared Name", Date.distantFuture)
        var h = fresh([unrelated])
        BSCore.attempts = [.init(id: "own", row: own)]
        await h._process(Job(appUUID: "source", appIdentifier: "original.id"))
        check("installs callback UUID, never future-dated same-name app", h.installs == ["own"])
        check("same-name unrelated build and its files survive", !Storage.shared.deleted.contains("unrelated") && !h.discarded.contains("unrelated"))

        let olderNamesake = Signed("namesake", "unrelated.id", "Shared Name", Date.distantPast)
        h = fresh([olderNamesake]); BSCore.attempts = [.init(id: "own", row: own)]
        await h._process(Job(appUUID: "source", appIdentifier: "original.id"))
        check("older same-name app is never deleted by apparent recency", !Storage.shared.deleted.contains("namesake") && !h.discarded.contains("namesake"))

        let concurrent = Signed("concurrent", "original.id", "Different Name", Date.distantFuture)
        h = fresh([concurrent]); BSCore.attempts = [.init(id: "own", row: own)]
        await h._process(Job(appUUID: "source", appIdentifier: "original.id"))
        check("concurrent same-identifier result cannot steal callback", h.installs == ["own"])
        check("ordinary import does not claim unproven same-identifier predecessor", !Storage.shared.deleted.contains("concurrent"))

        for id: String? in [nil, "", "deleted-result"] {
            h = fresh([concurrent]); BSCore.attempts = [.init(id: id)]
            await h._process(Job(appUUID: "source", appIdentifier: "original.id"))
            check("missing/empty/deleted receipt \(String(describing: id)) refuses fallback and all deletion",
                  h.installs.isEmpty && Storage.shared.deleted.isEmpty && h.discarded.isEmpty && !h._lastJobOutcome && LiveStatus.failures == 1)
        }

        h = fresh([own]); BSCore.attempts = [.init(id: "own")]
        await h._process(Job(appUUID: "source", appIdentifier: "original.id"))
        check("exact result fetch uses persisted UUID predicate", Storage.shared.context.requests > 0 && h.installs == ["own"])

        let ppq = Signed("ppq-result", "profile.generated.id", "Renamed", nil)
        h = fresh(); BSCore.attempts = [.init(id: "ppq-result", row: ppq)]
        await h._process(Job(appUUID: "source", appIdentifier: "original.id"))
        check("rewritten identifier and missing date still install exact result", h.installs == ["ppq-result"])

        let original = Signed("original", "original.id")
        let clone = Signed("clone", "clone.id")
        h = fresh([original]); h.sourceApp = original
        BSCore.attempts = [.init(id: "clone", row: clone)]
        await h._process(Job(appUUID: "original", appIdentifier: "original.id", options: Options(appIdentifier: "clone.id")))
        check("clone installs exact result but preserves source identity", h.installs == ["clone"] && !Storage.shared.deleted.contains("original"))

        let target = Signed("target", "target.id", "Old Name")
        let peer = Signed("peer", "target.id", "Peer Name")
        let result = Signed("updated", "target.id", "New Name")
        h = fresh([target, peer]); BSCore.attempts = [.init(id: "updated", row: result)]
        await h._process(Job(appUUID: "source", reason: .autoUpdate, appIdentifier: "original.id",
                             updateContext: UpdateSigningContext(targetUUID: "target")))
        check("update retires only its explicit target UUID, not identifier peers",
              h.installs == ["updated"] && Storage.shared.deleted.contains("target") && !Storage.shared.deleted.contains("peer"))

        h = fresh([original]); h.sourceApp = original
        BSCore.attempts = [.init(id: "ppq-result", row: ppq)]
        await h._process(Job(appUUID: "original", reason: .renewal, appIdentifier: "original.id"))
        check("renewal retires exact source even when effective identifier changes",
              h.installs == ["ppq-result"] && Storage.shared.deleted.contains("original"))

        h = fresh([original]); h.sourceApp = original; h._autoDeleteOldVersions = false
        BSCore.attempts = [.init(id: "own", row: own)]
        await h._process(Job(appUUID: "original", reason: .renewal, appIdentifier: "original.id"))
        check("auto-delete disabled preserves superseded source", Storage.shared.deleted.isEmpty && h.discarded.isEmpty)

        h = fresh([concurrent]); BSCore.attempts = [.init(id: "stale", error: NSError(domain: "test", code: 1))]
        let job = Job(appUUID: "source", appIdentifier: "original.id", options: Options(marker: "custom"), iconData: Data([1, 2]))
        await h._process(job)
        check("journal records this attempt's options and icon snapshot",
              BSJobJournal.shared.options == job.options && BSJobJournal.shared.icon == job.iconData)
        check("failed attempt does not install or delete; retry retains customization",
              h.installs.isEmpty && Storage.shared.deleted.isEmpty && h.retries.first?.options == job.options && h.retries.first?.iconData == job.iconData)
        BSCore.attempts = [.init(id: nil, row: own)]
        await h._process(h.retries[0])
        check("retry cannot reuse prior attempt callback or guess from records", h.installs.isEmpty && Storage.shared.deleted.isEmpty && !h._lastJobOutcome)
        let recovered = fresh()
        RECOVERY_CALL
        check("signing recovery forwards durable options and icon instead of globals",
              recovered.recoveredOptions == job.options && recovered.recoveredIcon == job.iconData)
        let queued = fresh()
        OptionsManager.shared.options = Options(marker: "queued-snapshot")
        _ = queued.enqueue(app: queued.sourceApp, force: true)
        check("enqueue freezes default options rather than resolving mutable globals later",
              queued.retries.first?.options?.marker == "queued-snapshot")
        let retried = fresh()
        OptionsManager.shared.options = Options(marker: "attempt-snapshot")
        BSCore.attempts = [.init(id: nil, error: NSError(domain: "test", code: 2))]
        await retried._process(Job(appUUID: "source", appIdentifier: "original.id"))
        check("retry freezes the resolved options of its first attempt", retried.retries.first?.options?.marker == "attempt-snapshot")
        let bulk = fresh()
        BULK_RECOVERY_CALL
        check("bulk recovery preserves options, icon and explicit update target",
              bulk.recoveredOptions == job.options && bulk.recoveredIcon == job.iconData && bulk.retries.last?.updateContext?.targetUUID == "target" && bulk.retries.last?.reason == .autoUpdate)
        let missingUpdate = fresh()
        if BULK_SUPPORTS_REASON {
            MISSING_UPDATE_CALL
            check("recovered update with missing context is refused, never downgraded", missingUpdate.retries.isEmpty)
        }
        let refusedClone = fresh()
        refusedClone.acceptsJob = false
        refusedClone.cloneApp(app: refusedClone.sourceApp)
        check("clone refusal reports one visible failure without install or accepted job",
              refusedClone.announcements == 1 && refusedClone.lastErrorMessage != nil && refusedClone.retries.isEmpty && refusedClone.installs.isEmpty)
        let acceptedClone = fresh()
        acceptedClone.cloneApp(app: acceptedClone.sourceApp)
        check("accepted clone does not announce duplicate failure or success", acceptedClone.announcements == 0 && acceptedClone.retries.count == 1)
        if failures > 0 { exit(1) }
    }
}
@main struct Main { static func main() async { await Harness.run() } }
'''
# Logging privacy annotations are an OSLog-only boundary, not behavior under test.
swift = swift.replace(', privacy: .public', '')
recovery = method(source, 'func recoverSigning(')
recovery_call = 'recovered.recoverSigning(uuid: "source", name: "App"'
if 'options:' in recovery.split('{', 1)[0]:
    recovery_call += ', options: job.options, iconData: job.iconData'
swift = swift.replace('        RECOVERY_CALL', '        ' + recovery_call + ')')
bulk_recovery = method(source, 'func enqueueRecovered(')
bulk_call = '_ = bulk.enqueueRecovered(uuid: "source", batch: nil'
if 'options:' in bulk_recovery.split('{', 1)[0]:
    bulk_call += ', options: job.options, iconData: job.iconData, updateContext: UpdateSigningContext(targetUUID: "target")'
swift = swift.replace('BULK_RECOVERY_CALL', bulk_call + ')')
has_reason = 'reason:' in bulk_recovery.split('{', 1)[0]
swift = swift.replace('BULK_SUPPORTS_REASON', 'true' if has_reason else 'false')
swift = swift.replace('MISSING_UPDATE_CALL', '_ = missingUpdate.enqueueRecovered(uuid: "source", batch: nil' + (', reason: .autoUpdate' if has_reason else '') + ')')
with tempfile.TemporaryDirectory(prefix='auto-sign-exact-identity-') as temp:
    path = Path(temp)
    main = path / 'Harness.swift'
    main.write_text(swift)
    exe = path / 'tests'
    subprocess.run(['xcrun', 'swiftc', '-parse-as-library', str(main), '-o', str(exe)], check=True, timeout=90)
    result = subprocess.run([str(exe)], timeout=20)
    raise SystemExit(result.returncode)
