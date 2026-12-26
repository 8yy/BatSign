#!/usr/bin/env python3
"""Compile real install policy in isolation; check UI integration boundaries."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
watcher = (root / 'BatSign/Utilities/BSInstallWatcher.swift').read_text()
device = (root / 'BatSign/Utilities/BSDeviceApps.swift').read_text()
identity = watcher[watcher.index('struct BuildIdentity:'):watcher.index('enum BSInstallProbe {')]
policy = watcher[watcher.index('struct InstallEvidence:'):watcher.index('// MARK: - The watcher')]
reading = device[device.index('enum BSAppStatus:'):device.index('enum BSDeviceApps {')]
tests = r'''
var failures = 0
func check(_ name: String, _ condition: Bool) {
    if !condition { print("FAIL: \(name)"); failures += 1 }
    else { print("PASS: \(name)") }
}
let old = BuildIdentity(version: "1", build: "10")
let new = BuildIdentity(version: "1", build: "11")
let unknown = BuildIdentity(version: nil, build: nil)
func decide(_ identity: BuildIdentity, baseline: BuildIdentity = old, expected: BuildIdentity = new,
            fraction: Double? = nil, wasInstalled: Bool = true, path: String? = nil,
            baselineStamp: String? = nil, sawInFlight: Bool = false, sawEnd: Bool = false) -> InstallVerdict {
    BSInstallVerdict.decide(InstallEvidence(wasInstalled: wasInstalled, baselineStamp: baselineStamp,
        baselineIdentity: baseline, expected: expected,
        reading: BSAppReading(isInRegistry: true, identity: identity, path: path, name: nil,
            installFraction: fraction, registryAnswered: true, canTellAbsence: true, takenAt: Date()),
        sawProgress: sawInFlight || sawEnd, sawInFlight: sawInFlight, sawInstallAtEnd: sawEnd))
}
check("conflicting build cannot match shared version", !old.agrees(with: new))
check("old registry while progress exists stays installing", decide(old, fraction: 0.4) == .installing(fraction: 0.4))
check("progress disappearing is not a landing", decide(old, sawInFlight: true) == .waiting)
check("completed progress disappearing is not a landing", decide(old, sawEnd: true) == .waiting)
check("unknown baseline is not changed-build evidence", decide(new, baseline: unknown) == .waiting)
check("expected new build with known old baseline lands", decide(new).landingReason != nil)
check("same build reinstallation without evidence waits", decide(new, baseline: new) == .waiting)
check("changed fingerprint still lands", decide(new, baseline: new, path: "new", baselineStamp: "old").landingReason != nil)
check("first install with expected build lands", decide(new, wasInstalled: false).landingReason != nil)
check("first registry entry with wrong build waits", decide(old, wasInstalled: false) == .waiting)
if failures > 0 { exit(1) }
'''
with tempfile.TemporaryDirectory(prefix='install-truth-') as temp:
    source = Path(temp) / 'main.swift'
    source.write_text('import Foundation\nenum BSDeviceApps { enum BundleStamp { static func of(_ path: String) -> String { path } } }\n' + identity + reading + policy + tests)
    binary = Path(temp) / 'tests'
    subprocess.run(['swiftc', str(source), '-o', str(binary)], check=True)
    result = subprocess.run([str(binary)])

store = (root / 'BatSign/Views/Common/BSStore.swift').read_text()
one = (root / 'BatSign/Views/Sources/Apps/OneViewInstallView.swift').read_text()
handler = (root / 'BatSign/Utilities/Handlers/AppFileHandler.swift').read_text()
checks = {
    'pill uses install verdict rather than registry/progress shortcut': 'BSInstallVerdict.decide(' in store and 'if probe.1, started' not in store,
    'pill installation flag is not fraction based': 'if let installFraction, installFraction >= 0.999 { return true }' not in store,
    'Signed alone offers Install, not Open': 'if newestSigned != nil {\n\t\t\treturn .installed' not in one,
    'collect mode ends neutrally': 'LiveStatus.finish(' not in handler[handler.index('if BSPendingSign.shared.collect'):handler.index('/// Enqueue, and say')],
    'missing fraction is not painted as completed progress': 'progress: fraction ?? 1,' not in watcher,
}
for name, passed in checks.items():
    print(('PASS: ' if passed else 'FAIL: ') + name)
raise SystemExit(result.returncode or (0 if all(checks.values()) else 1))
