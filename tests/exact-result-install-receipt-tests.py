#!/usr/bin/env python3
"""Execute the production receipt policy with real staged plists, without an app build."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
helper = ROOT / "BatSign/Utilities/BSInstallReceipt.swift"
watcher = (ROOT / "BatSign/Utilities/BSInstallWatcher.swift").read_text()
device = (ROOT / "BatSign/Utilities/BSDeviceApps.swift").read_text()
identity = watcher[watcher.index("struct BuildIdentity:"):watcher.index("enum BSInstallProbe {")]
policy = watcher[watcher.index("struct InstallEvidence:"):watcher.index("// MARK: - The watcher")]
reading = device[device.index("enum BSAppStatus:"):device.index("enum BSDeviceApps {")]
if not helper.exists():
    # Run the existing receiver and completion predicates, rather than failing on
    # the missing helper/compiler symbol. These are the behaviors being replaced.
    library = (ROOT / "BatSign/Views/Library/LibraryView.swift").read_text()
    preview = (ROOT / "BatSign/Views/Library/Install/InstallPreviewView.swift").read_text()
    assert "if let latest = _signedApps.first" in library
    assert "reading.identity.version == expected" in preview
    legacy = r'''
let own = "first-signing", later = "second-signing"
let records = [later, own]
let routed = records.first
print(routed == own ? "PASS: out-of-order signing" : "FAIL: out-of-order signing installs another result")
let remaining = [later]
print(remaining.first == nil ? "PASS: deleted result refused" : "FAIL: deleted result installs unrelated latest row")
let expected = "1.0", installedVersion = "1.0"
print(installedVersion != expected ? "PASS: old build refused" : "FAIL: build 10 confirms requested build 11 sharing version 1.0")
exit(1)
'''
    source = "import Foundation\n" + legacy
else:
    source = "import Foundation\nenum BSDeviceApps { enum BundleStamp { static func of(_ path: String) -> String { path } } }\n" + identity + reading + policy + helper.read_text() + r'''
var failures = 0
func check(_ name: String, _ condition: Bool) {
    print("\(condition ? "PASS" : "FAIL"): \(name)")
    if !condition { failures += 1 }
}
let old = BuildIdentity(version: "1.0", build: "10")
let new = BuildIdentity(version: "1.0", build: "11")
func read(_ identity: BuildIdentity, installed: Bool = true, fraction: Double? = nil, path: String? = nil,
          answered: Bool = true, absence: Bool = true) -> BSAppReading {
    BSAppReading(isInRegistry: installed, identity: identity, path: path, name: nil,
        installFraction: fraction, registryAnswered: answered, canTellAbsence: absence, takenAt: Date())
}
let dir = URL(fileURLWithPath: CommandLine.arguments[1])
let bundle = dir.appendingPathComponent("Actual.app", isDirectory: true)
try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
let plist = bundle.appendingPathComponent("Info.plist")
func writePlist(_ info: [String: Any]) throws {
    try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0).write(to: plist)
}
try writePlist(["CFBundleIdentifier": "actual.staged.id", "CFBundleShortVersionString": "1.0", "CFBundleVersion": "11"])
let receipt = try BSInstallReceipt(signedAppID: "first-signing", stagedBundle: bundle)
check("receipt takes identifier, marketing version and build from binary staged plist",
      receipt.bundleID == "actual.staged.id" && receipt.expected == new && receipt.signedAppID == "first-signing")
let first = BSSignedInstallHandoff.notification(signedAppID: "first-signing")
let second = BSSignedInstallHandoff.notification(signedAppID: "second-signing")
let results = Set(["second-signing", "first-signing"])
check("out-of-order signings retain their own persisted IDs",
      BSSignedInstallHandoff.signedAppID(from: first, availableIDs: results) == "first-signing" &&
      BSSignedInstallHandoff.signedAppID(from: second, availableIDs: results) == "second-signing")
check("deleted signing result refuses unrelated latest row",
      BSSignedInstallHandoff.signedAppID(from: first, availableIDs: ["second-signing"]) == nil)
check("missing and malformed IDs have no fallback",
      BSSignedInstallHandoff.signedAppID(from: Notification(name: first.name), availableIDs: results) == nil &&
      BSSignedInstallHandoff.signedAppID(from: Notification(name: first.name, userInfo: ["signedAppID": 1]), availableIDs: results) == nil)
let baseline = read(old)
check("old build sharing marketing version cannot confirm requested build", receipt.verdict(baseline: baseline, reading: read(old)) == .waiting)
check("cancelled progress leaves old build unconfirmed", receipt.verdict(baseline: baseline, reading: read(old), sawProgress: true) == .waiting)
check("known older build replaced with requested build confirms without progress", receipt.verdict(baseline: baseline, reading: read(new)).landingReason != nil)
check("requested build already present is insufficient", receipt.verdict(baseline: read(new), reading: read(new)) == .waiting)
check("unknown baseline is never assumed absent", receipt.verdict(baseline: .unknown, reading: read(new)) == .waiting)
check("partial registry version plus changed stamp cannot confirm requested build", receipt.verdict(baseline: read(old, path: "old"), reading: read(BuildIdentity(version: "1.0", build: nil), path: "new")) == .waiting)
check("unrelated marketing version with matching build is refused", receipt.verdict(baseline: baseline, reading: read(BuildIdentity(version: "2.0", build: "11"))) == .waiting)
check("registry unreadable cannot confirm", receipt.verdict(baseline: baseline, reading: read(new, answered: false)) == .waiting)
check("active replacement remains installing", receipt.verdict(baseline: baseline, reading: read(old, fraction: 0.4)) == .installing(fraction: 0.4))
check("authoritative absence then requested build confirms", receipt.verdict(baseline: read(old, installed: false), reading: read(new)).landingReason != nil)
check("same-build rewrite uses existing fingerprint policy", receipt.verdict(baseline: read(new, path: "old"), reading: read(new, path: "new"), baselineStamp: "old").landingReason != nil)
try writePlist(["CFBundleIdentifier": "actual.staged.id", "CFBundleShortVersionString": "1.0"])
let noBuild = try BSInstallReceipt(signedAppID: "first-signing", stagedBundle: bundle)
check("missing staged build permits preparation but cannot verify exact installation", noBuild.verdict(baseline: baseline, reading: read(new)) == .waiting)
try writePlist(["CFBundleIdentifier": "", "CFBundleShortVersionString": "1.0", "CFBundleVersion": "11"])
do {
    _ = try BSInstallReceipt(signedAppID: "first-signing", stagedBundle: bundle)
    check("missing staged identity rejected", false)
} catch { check("missing staged identity rejected", true) }
if failures > 0 { exit(1) }
'''
with tempfile.TemporaryDirectory(prefix="exact-install-receipt-") as temp:
    main = Path(temp) / "main.swift"
    main.write_text(source)
    binary = Path(temp) / "tests"
    subprocess.run(["swiftc", str(main), "-o", str(binary)], check=True)
    result = subprocess.run([str(binary), temp])
    if result.returncode:
        raise SystemExit(result.returncode)

signing = (ROOT / "BatSign/Views/Signing/SigningView.swift").read_text()
preview = (ROOT / "BatSign/Views/Library/Install/InstallPreviewView.swift").read_text()
checks = {
    "signing consumes its own persisted ID": "onSigned:" in signing and "BSTabSelection.shared.requestSignedInstall(signedAppID)" in signing,
    "completion does not use mutable marketing version": "reading.identity.version == expected" not in preview and "receipt.verdict(" in preview,
    "staged receipt exists before handoff": preview.index("BSInstallReceipt(") < preview.index("UIApplication.shared.open(installURL)"),
    "completion poll is armed before opening handoff": preview.index("progressTask = startInstallProgressPolling(", preview.index("let installURL")) < preview.index("UIApplication.shared.open(installURL)"),
    "Open uses staged bundle identity": "UIApplication.openApp(with: receipt.bundleID)" in preview,
}
for name, passed in checks.items():
    print(("PASS: " if passed else "FAIL: ") + name)
raise SystemExit(0 if all(checks.values()) else 1)
