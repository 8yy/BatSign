#!/usr/bin/env python3
"""Scoped hand-off regressions, plus executable tests of retained-server ownership.

The Swift harness extracts the production lifetime methods, substitutes only the
660-second clock, and supplies lightweight server/archive/keepalive dependencies.
No iOS app launch or change to the local installation backend is required.
"""
import pathlib
import re
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
SOURCE = ROOT / "BatSign/Backend/Observable/AutoSignManager.swift"
ACTIVITY_LOG = ROOT / "BatSign/Backend/Observable/ActivityLog.swift"
INSTALL_PREVIEW = ROOT / "BatSign/Views/Library/Install/InstallPreviewView.swift"
ARCHIVE_HANDLER = ROOT / "BatSign/Utilities/Handlers/ArchiveHandler.swift"


def method(source, name):
    start = source.index(name)
    opening = source.index("{", start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


class HandOffRegressionTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.source = SOURCE.read_text()

    def test_notification_reuses_only_matching_app_uuid(self):
        body = method(self.source, "private func _handleInstallRequest")
        self.assertRegex(body, r"if let pending = _retainedHandOff\(uuid: uuid\)")

    def test_refused_notification_open_preserves_pending_and_accepted_guard(self):
        body = method(self.source, "private func _handleInstallRequest")
        pending_branch = body[:body.index("let request: NSFetchRequest")]
        self.assertNotIn("_pendingHandOff = nil", pending_branch)
        self.assertIn("guard !pending.accepted", pending_branch)
        self.assertIn("guard !pending.isOpening", pending_branch)
        self.assertIn("_pendingHandOffs[pending.key]?.id == pending.id", pending_branch)

    def test_retry_result_is_keyed_by_hand_off_identity_not_reused_url(self):
        body = method(self.source, "private func _offerHandOffAgain")
        self.assertIn("guard !pending.accepted", body)
        self.assertIn("guard !pending.isOpening", body)
        self.assertIn("_pendingHandOffs[pending.key]?.id == pending.id", body)
        self.assertNotIn("_pendingHandOff?.url == pending.url", body)

    def test_auto_sign_does_not_log_unverified_install_as_installed(self):
        for name, kind in (
            ("private func _offerHandOffAgain", "installRequested"),
            ("private func _offerHandOffFellBack", "installUnconfirmed"),
            ("private func _handleInstallRequest", "installRequested"),
            ("private func _attemptSilentInstall", "installDeferred"),
            ("private func _serverInstall", "installRequested"),
        ):
            with self.subTest(name=name):
                body = method(self.source, name)
                self.assertIsNone(re.search(r"log\(\s*\.installed,", body))
                self.assertIsNotNone(re.search(rf"log\(\s*\.{kind},", body))
        self.assertIsNone(re.search(r"install prompt (shown|never answered)", self.source))

    def test_persisted_install_activity_keeps_confirmed_and_relabels_known_legacy_entries(self):
        swift_test = r'''
import Foundation
let fixture = Data("""
[
    {"date":0,"kind":"installed","app":"Retried","detail":"install prompt offered again"},
    {"date":1,"kind":"installed","app":"Unanswered","detail":"install prompt never answered"},
    {"date":2,"kind":"installed","app":"Notification","detail":"install prompt shown"},
    {"date":3,"kind":"installed","app":"On Battery","detail":"Signed successfully; installation paused until charging"},
    {"date":4,"kind":"installed","app":"Confirmed","detail":"Installed on this iPhone"},
    {"date":5,"kind":"installed","app":"No Detail"},
    {"date":6,"kind":"installed","app":"Initial","detail":"install prompt asked for"},
    {"date":7,"kind":"installed","app":"Initial Background","detail":"install prompt asked for in the background"}
]
""".utf8)
let entries = try JSONDecoder().decode([ActivityEntry].self, from: fixture)
let expected = ["installRequested", "installUnconfirmed", "installRequested", "installDeferred", "installed", "installed", "installRequested", "installRequested"]
precondition(entries.count == expected.count)
for (entry, rawKind) in zip(entries, expected) {
    precondition(entry.kind.rawValue == rawKind, "\(entry.app) must decode to \(rawKind), not \(entry.kind)")
}
precondition(entries[2].detail != "install prompt shown", "legacy details must not claim iOS displayed a prompt")
precondition(entries[1].detail != "install prompt never answered", "legacy details must not imply a visible prompt")
let saved = try JSONEncoder().encode(entries)
let reloaded = try JSONDecoder().decode([ActivityEntry].self, from: saved)
precondition(reloaded == entries, "migration must preserve rows across subsequent saves")
'''
        with tempfile.TemporaryDirectory(prefix="install-activity-") as tmp:
            path = pathlib.Path(tmp)
            main = path / "main.swift"
            main.write_text(swift_test)
            subprocess.run(["xcrun", "swiftc", str(ACTIVITY_LOG), str(main), "-o", str(path / "test")], check=True)
            result = subprocess.run([str(path / "test")], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr.splitlines()[0] if result.stderr else result.stdout)

    def test_manual_sheet_guards_only_active_handoff_and_can_cancel(self):
        preview = INSTALL_PREVIEW.read_text()
        self.assertIn(".interactiveDismissDisabled(isHandOffActive)", preview)
        self.assertIn("didStartInstall && !didReachTerminalStatus", preview)
        self.assertLess(preview.index("didStartInstall = true"), preview.index("UIApplication.shared.open(installURL)"))
        self.assertIn("else if isHandOffActive", method(preview, "private func _button"))
        cancel = method(preview, "private func _cancelInstall()")
        self.assertIn("guard isHandOffActive", cancel)
        self.assertIn("viewModel.status = .broken(", cancel)
        self.assertLess(cancel.index("viewModel.status = .broken("), cancel.index("dismiss()"))
        watchdog = method(preview, "private func startServerStateWatchdog")
        self.assertEqual(watchdog.count("viewModel.status = .broken("), 2)
        self.assertIn("didEndHandOff = true", preview)
        self.assertIn("installDeadlineTask?.cancel()", preview)

    def test_manual_timeout_unlocks_dismissal_and_tears_down_executable(self):
        preview = INSTALL_PREVIEW.read_text()
        watchdog = method(preview, "private func startServerStateWatchdog")
        watchdog = watchdog.replace("addingTimeInterval(660)", "addingTimeInterval(5)")
        watchdog = watchdog.replace("addingTimeInterval(90)", "addingTimeInterval(0)")
        production = "\n".join([
            watchdog,
            method(preview, "private static func sameNonterminalStatus"),
            method(preview, "private var isHandOffActive"),
            method(preview, "private var didReachTerminalStatus"),
            method(preview, "private func _endHandOff()"),
            method(preview, "private func _cancelInstall()"),
        ])
        swift = '''import Foundation
extension String { static func localized(_ value: String) -> String { value } }
@MainActor final class InstallerStatusViewModel {
    enum InstallerStatus {
        case none, ready, sendingManifest, sendingPayload, installing, completed, broken(Error)
    }
    var status: InstallerStatus = .none { didSet { onStatus?(status) } }
    var onStatus: ((InstallerStatus) -> Void)?
}
@MainActor final class BSJobKeepAlive {
    static let shared = BSJobKeepAlive()
    enum Reason { case manualInstall }
    var ends = 0
    func end(_ reason: Reason) { ends += 1 }
}
final class Installer { var stops = 0; func stop() { stops += 1 } }
final class Archive { var cleans = 0; func clean() { cleans += 1 } }
@MainActor final class Harness {
    let viewModel = InstallerStatusViewModel()
    let installer = Installer()
    let archive: Archive? = Archive()
    var preparationTask: Task<Void, Never>?
    var progressTask: Task<Void, Never>?
    var installDeadlineTask: Task<Void, Never>?
    var didStartInstall = false
    var didEndHandOff = false
    var dismissals = 0
    func dismiss() { dismissals += 1 }
    init() {
        viewModel.onStatus = { [weak self] in
            switch $0 {
            case .completed, .broken: self?._endHandOff()
            default: break
            }
        }
    }
''' + production + '''
    static func check() async {
        let timeout = Harness()
        precondition(!timeout.isHandOffActive, "preparation must be dismissible")
        timeout.didStartInstall = true
        timeout.viewModel.status = .ready
        precondition(timeout.isHandOffActive, "hand-off must disallow a swipe")
        let deadline = timeout.startServerStateWatchdog(viewModel: timeout.viewModel)
        timeout.installDeadlineTask = deadline
        await deadline.value
        precondition(!timeout.isHandOffActive, "timeout must restore dismissal")
        precondition(timeout.installDeadlineTask == nil)
        precondition(timeout.installer.stops == 1 && timeout.archive?.cleans == 1)
        timeout.viewModel.status = .sendingManifest
        precondition(!timeout.isHandOffActive, "a late server update must not re-lock dismissal")
        timeout._endHandOff()
        precondition(timeout.installer.stops == 1 && BSJobKeepAlive.shared.ends == 1)
        let canceled = Harness()
        canceled.didStartInstall = true
        canceled._cancelInstall()
        precondition(canceled.dismissals == 1 && !canceled.isHandOffActive)
        precondition(canceled.installer.stops == 1 && canceled.archive?.cleans == 1)
        precondition(BSJobKeepAlive.shared.ends == 2)
        print("PASS manual timeout, swipe restoration, cancellation, and single cleanup")
    }
}
@main struct Main {
    static func main() async { await Harness.check() }
}
'''
        with tempfile.TemporaryDirectory(prefix="manual-handoff-") as tmp:
            path = pathlib.Path(tmp)
            (path / "Harness.swift").write_text(swift)
            subprocess.run(["xcrun", "swiftc", "-parse-as-library", str(path / "Harness.swift"), "-o", str(path / "test")], check=True)
            subprocess.run([str(path / "test")], check=True, timeout=10)

    def test_saved_ipa_sharing_requires_explicit_recovery_when_files_cannot_open(self):
        archive = ARCHIVE_HANDLER.read_text()
        preview = INSTALL_PREVIEW.read_text()
        self.assertIn("async throws -> URL", method(archive, "func moveToArchive"))
        self.assertNotIn("UIApplication", method(archive, "func moveToArchive"))
        sharing = preview.split("if isSharing {", 1)[1].split("if _installationMethod == 0 {", 1)[0]
        self.assertIn("if let filesURL =", sharing)
        self.assertIn("await UIApplication.shared.open(filesURL)", sharing)
        self.assertIn("savedArchiveForRecovery = package", sharing)
        self.assertNotIn("UIActivityViewController.show", sharing.split("if _useShareSheet {", 1)[1].split("return", 1)[1])
        self.assertIn("ShareLink(item: package)", preview)

    def test_independent_expiry_and_aggregate_hold_executable(self):
        retain = method(self.source, "private static func _retainInstaller")
        end = method(self.source, "private func _endInstallHandOff")
        release = method(self.source, "private static func _releaseInstaller")
        declarations = "\n".join(line for line in self.source.splitlines() if re.match(
            r"\s*private static var (_liveInstallers|_liveArchiveHandlers|_installerExpiries):", line))
        swift = '''import Foundation
final class ServerInstaller {
    var stops = 0
    func stop() { stops += 1 }
}
final class ArchiveHandler {
    var cleans = 0
    func clean() { cleans += 1 }
}
@MainActor final class BSJobKeepAlive {
    static let shared = BSJobKeepAlive()
    enum Reason { case installer }
    var begins = 0
    var ends = 0
    func begin(_ reason: Reason) { begins += 1 }
    func end(_ reason: Reason) { ends += 1 }
}
@MainActor final class BSInstallWatcher {
    static let shared = BSInstallWatcher()
    var isFollowing = false
}
@MainActor final class Harness {
    struct Pending { let installerID: ObjectIdentifier; var isOpening = false }
    static let shared = Harness()
    private var _pendingHandOffs: [String: Pending] = [:]
    private func _removeHandOffs(installerID: ObjectIdentifier) {
        _pendingHandOffs = _pendingHandOffs.filter { $0.value.installerID != installerID }
    }
''' + declarations + "\n" + retain + "\n" + release + "\n" + end + '''
    static func check() async throws {
        let first = ServerInstaller(), second = ServerInstaller()
        let h1 = ArchiveHandler(), h2 = ArchiveHandler()
        _retainInstaller(first)
        _liveArchiveHandlers[ObjectIdentifier(first)] = h1
        try await Task.sleep(nanoseconds: 80_000_000)
        _retainInstaller(second)
        _liveArchiveHandlers[ObjectIdentifier(second)] = h2
        precondition(_installerExpiries.count == 2, "second retention cancelled first expiry")
        precondition(BSJobKeepAlive.shared.begins == 1, "hold must be aggregate")
        try await Task.sleep(nanoseconds: 60_000_000)
        precondition(first.stops == 1 && h1.cleans == 1, "first installer did not expire independently")
        precondition(second.stops == 0 && h2.cleans == 0, "first expiry retired the second installer")
        precondition(BSJobKeepAlive.shared.ends == 0, "first expiry released last installer's hold")
        try await Task.sleep(nanoseconds: 100_000_000)
        precondition(second.stops == 1 && h2.cleans == 1)
        precondition(_installerExpiries.isEmpty && _liveInstallers.isEmpty && _liveArchiveHandlers.isEmpty)
        precondition(BSJobKeepAlive.shared.ends == 1, "final expiry did not release hold once")
        _retainInstaller(first)
        _retainInstaller(second)
        _liveArchiveHandlers[ObjectIdentifier(first)] = h1
        _liveArchiveHandlers[ObjectIdentifier(second)] = h2
        shared._endInstallHandOff()
        shared._endInstallHandOff()
        precondition(_installerExpiries.isEmpty && _liveInstallers.isEmpty && _liveArchiveHandlers.isEmpty)
        precondition(first.stops == 2 && second.stops == 2 && h1.cleans == 2 && h2.cleans == 2)
        precondition(BSJobKeepAlive.shared.ends == 2, "repeated teardown released hold twice")
        try await Task.sleep(nanoseconds: 150_000_000)
        precondition(BSJobKeepAlive.shared.ends == 2, "cancelled expiry released hold later")
        print("PASS independent expiry, aggregate keepalive, cleanup and idempotent teardown")
    }
}
@main struct Main {
    static func main() async throws { try await Harness.check() }
}
'''
        swift = swift.replace("AutoSignManager.shared", "Harness.shared")
        swift = swift.replace("660_000_000_000", "120_000_000")
        with tempfile.TemporaryDirectory(prefix="autosign-handoff-") as tmp:
            path = pathlib.Path(tmp)
            (path / "Harness.swift").write_text(swift)
            subprocess.run(["xcrun", "swiftc", "-parse-as-library", str(path / "Harness.swift"), "-o", str(path / "test")], check=True)
            subprocess.run([str(path / "test")], check=True)


if __name__ == "__main__":
    unittest.main(verbosity=2)
