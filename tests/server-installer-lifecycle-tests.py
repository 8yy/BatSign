#!/usr/bin/env python3
"""Run extracted production status/stop methods; no Vapor or whole-app build."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
INSTALLER = ROOT / "BatSign/Backend/Server/ServerInstaller.swift"
VIEW_MODEL = ROOT / "BatSign/Backend/Observable/InstallerStatusViewModel.swift"


def block(source, signature):
    start = source.index(signature)
    opening = source.index("{", start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


def declaration(source, prefix):
    return next(line.strip() for line in source.splitlines() if line.strip().startswith(prefix))


class ServerInstallerLifecycleTests(unittest.TestCase):
    def test_extracted_production_lifecycle(self):
        source = INSTALLER.read_text()
        status_enum = block(VIEW_MODEL.read_text(), "enum InstallerStatus {")
        fields = "\n".join(declaration(source, prefix) for prefix in (
            "private var _needsShutdown", "private(set) var lifecycleGeneration",
            "private var _server:", "private var backgroundTaskManager:",
            "var packageUrl:", "var localManifest:",
        ))
        methods = "\n".join(block(source, signature) for signature in (
            "var isAvailable:", "func stop()", "private func _shutdownServer()",
            "private func _updateStatus(",
        ))
        fixture = r'''
import Foundation

final class InstallerStatusViewModel {
    STATUS_ENUM
    var status: InstallerStatus = .ready
}

// Only server/background-task dependencies are faked. The status enum, stored
// lifecycle fields, availability, status dispatch, stop and shutdown are extracted.
final class Application {
    final class Listener {
        var shutdowns = 0
        func shutdown() { shutdowns += 1 }
    }
    let server = Listener()
    var shutdowns = 0
    func shutdown() { shutdowns += 1 }
}
final class BackgroundTaskManager {
    var stops = 0
    func stop() { stops += 1 }
}
final class ServerInstaller {
    FIELDS
    let viewModel = InstallerStatusViewModel()
    init(server: Application = Application(), background: BackgroundTaskManager = BackgroundTaskManager()) {
        _server = server
        _needsShutdown = true
        backgroundTaskManager = background
        packageUrl = URL(fileURLWithPath: "/tmp/lifecycle-fixture.ipa")
        localManifest = Data([1])
    }
    func enqueue(_ status: InstallerStatusViewModel.InstallerStatus) { _updateStatus(status) }
    // Simulates a new live session to distinguish generation from availability.
    func replaceServerForTest() { _server = Application(); _needsShutdown = true }
    var backgroundReleased: Bool { backgroundTaskManager == nil }
    METHODS
}

var checks = 0
var failures = 0
func check(_ name: String, _ condition: Bool) {
    checks += 1
    if !condition { failures += 1 }
    print("\(condition ? "PASS" : "FAIL"): \(name)")
}
func label(_ status: InstallerStatusViewModel.InstallerStatus) -> String {
    switch status {
    case .none: return "none"
    case .ready: return "ready"
    case .sendingManifest: return "sendingManifest"
    case .sendingPayload: return "sendingPayload"
    case .installing: return "installing"
    case .completed(.success): return "completed.success"
    case .completed(.failure(let error)): return "completed.failure.\((error as NSError).code)"
    case .broken(let error): return error is CancellationError ? "broken.cancelled" : "broken.\((error as NSError).code)"
    }
}
// FIFO main-queue marker: all queued status assignments have run when it fires.
// The deadline bounds failures without relying on arbitrary sleeps.
func drainMainQueue() {
    var drained = false
    DispatchQueue.main.async { drained = true }
    let deadline = Date().addingTimeInterval(2)
    while !drained && Date() < deadline {
        _ = RunLoop.main.run(mode: .default, before: deadline)
    }
    check("main queue drained", drained)
}

check("harness starts on main thread", Thread.isMainThread)
let updates: [InstallerStatusViewModel.InstallerStatus] = [.sendingManifest, .sendingPayload, .installing]
let error = NSError(domain: "LifecycleFixture", code: 73)
let terminals: [InstallerStatusViewModel.InstallerStatus] = [
    .completed(.success(())), .completed(.failure(error)), .broken(error), .broken(CancellationError()),
]
for update in updates {
    let active = ServerInstaller()
    active.enqueue(update)
    check("\(label(update)) remains asynchronous", label(active.viewModel.status) == "ready")
    drainMainQueue()
    check("active session accepts \(label(update))", label(active.viewModel.status) == label(update))

    for terminal in terminals {
        for terminalBeforeEnqueue in [false, true] {
            let installer = ServerInstaller()
            if terminalBeforeEnqueue { installer.viewModel.status = terminal }
            installer.enqueue(update)
            if !terminalBeforeEnqueue { installer.viewModel.status = terminal }
            drainMainQueue()
            let actual = label(installer.viewModel.status)
            check("\(label(update)) preserves \(label(terminal)) (terminal \(terminalBeforeEnqueue ? "before enqueue" : "before delivery")); actual=\(actual)", actual == label(terminal))
        }
    }

    let stopped = ServerInstaller()
    stopped.enqueue(update)
    stopped.stop()
    drainMainQueue()
    check("queued \(label(update)) ignored after stop", label(stopped.viewModel.status) == "ready")
    stopped.enqueue(update)
    drainMainQueue()
    check("\(label(update)) submitted after stop ignored", label(stopped.viewModel.status) == "ready")

    let replaced = ServerInstaller()
    replaced.enqueue(update)
    replaced.stop()
    replaced.replaceServerForTest()
    drainMainQueue()
    check("old-generation \(label(update)) ignored even with available server", label(replaced.viewModel.status) == "ready")
}

let server = Application(), background = BackgroundTaskManager()
let stopped = ServerInstaller(server: server, background: background)
stopped.viewModel.status = .broken(CancellationError())
let generation = stopped.lifecycleGeneration
stopped.stop()
stopped.stop()
check("each stop invalidates generation", stopped.lifecycleGeneration == generation + 2)
check("repeated stop shuts server/listener down only once", server.shutdowns == 1 && server.server.shutdowns == 1)
check("stop releases server, package and manifest", !stopped.isAvailable && stopped.packageUrl == nil && stopped.localManifest == nil)
check("stop ends and releases background task once", background.stops == 1 && stopped.backgroundReleased)
check("stop preserves cancellation result", label(stopped.viewModel.status) == "broken.cancelled")
print("RESULT: \(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
'''
        fixture = fixture.replace("STATUS_ENUM", status_enum).replace("FIELDS", fields).replace("METHODS", methods)
        with tempfile.TemporaryDirectory(prefix="server-installer-lifecycle-") as temp:
            swift = Path(temp) / "main.swift"
            binary = Path(temp) / "lifecycle-tests"
            swift.write_text(fixture)
            build = subprocess.run(
                ["swiftc", str(swift), "-o", str(binary)],
                capture_output=True, text=True, timeout=60,
            )
            self.assertEqual(build.returncode, 0, build.stdout + build.stderr)
            self.assertEqual(build.stderr, "", build.stderr)
            run = subprocess.run([str(binary)], capture_output=True, text=True, timeout=15)
            print(run.stdout, end="", flush=True)
            self.assertEqual(run.returncode, 0, run.stdout + run.stderr)


if __name__ == "__main__":
    unittest.main()
