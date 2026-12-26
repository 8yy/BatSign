#!/usr/bin/env python3
"""Compile the storefront's actual pure policy and check lifecycle wiring."""
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[1]
store = (root / 'BatSign/Views/Common/BSStore.swift').read_text()
one = (root / 'BatSign/Views/Sources/Apps/OneViewInstallView.swift').read_text()
checks = {
    'transfer completion uses transfer fact': 'private var _transferIsComplete: Bool { download?.didFinishTransfer == true }' in store,
    'pill refreshes on foreground': 'UIApplication.didBecomeActiveNotification' in store,
    'one-view refreshes on foreground': 'UIApplication.didBecomeActiveNotification' in one,
    'one-view consumes installed snapshot': 'installedIdentifier: _deviceState.installedIdentifier' in one,
}
for name, passed in checks.items():
    print(('PASS: ' if passed else 'FAIL: ') + name)
if not all(checks.values()):
    raise SystemExit(1)
policy = store[store.index('enum BSStoreInstallPolicy {'):store.index('// MARK: - Source offering matching')]
device = (root / 'BatSign/Utilities/BSDeviceApps.swift').read_text()
# Extract the production pure proxy policy, not a test-side reimplementation.
proxy_policy = device[device.index('enum BSInstalledProxyPolicy {'):device.index('enum BSDeviceApps {')]
policy += proxy_policy
assert 'guard canTellAbsence else { return .unknown }' in device, 'Filtered list must not establish absent status'
assert 'case openOrInstall' in store, 'Idle matched Signed needs a distinct action, not installed truth'
assert 'UIApplication.tryOpenApp(with:' in store, 'Primary action must use accepted BOOL'
assert 'UIApplication.tryOpenApp(with:' in one, 'One-view must use the same fallback'
assert 'installation not verified' in store, 'Launch attempt must not record install success'
launcher = (root / 'NimbleKit/Sources/NimbleExtensions/UIApplication/UIApplication+open_private.swift').read_text()
assert '-> ObjCBool' in launcher and 'func tryOpenApp(with identifier: String) -> Bool' in launcher
assert 'object.responds(to: selector)' in launcher
assert 'openApplication(object, selector, identifier as NSString).boolValue' in launcher
tests = r'''
func check(_ name: String, _ ok: Bool) { if !ok { fatalError(name) }; print("PASS: \(name)") }
check("idle installed exact ID opens", BSStoreInstallPolicy.canOpen(inRegistry: true, installing: false, active: false))
check("active update cannot open from registry", !BSStoreInstallPolicy.canOpen(inRegistry: true, installing: false, active: true))
for fraction: Double? in [0, 0.42, 1, nil] {
    check("idle installed app opens with stale fraction \(String(describing: fraction))", BSStoreInstallPolicy.canOpen(inRegistry: true, installing: fraction != nil, active: false))
    check("active update never completes from stale fraction \(String(describing: fraction))", !BSStoreInstallPolicy.canOpen(inRegistry: true, installing: fraction != nil, active: true))
}
check("active update with stale progress cannot open", !BSStoreInstallPolicy.canOpen(inRegistry: true, installing: true, active: true))
check("progress alone cannot prove installation", !BSStoreInstallPolicy.canOpen(inRegistry: false, installing: true, active: false))
check("unknown is not installed", !BSStoreInstallPolicy.canOpen(inRegistry: false, installing: false, active: false))
check("exact proxy path and version prove installed", BSInstalledProxyPolicy.accepts(requested: "app.id", actual: "app.id", path: "/private/var/containers/Bundle/Application/UUID/App.app", version: "1.2", build: nil, installedMarker: nil))
check("explicit uninstalled proxy rejected", !BSInstalledProxyPolicy.accepts(requested: "app.id", actual: "app.id", path: "/private/var/containers/Bundle/Application/UUID/App.app", version: "1.2", build: "2", installedMarker: false))
check("placeholder proxy rejected", !BSInstalledProxyPolicy.accepts(requested: "app.id", actual: "app.id", path: nil, version: nil, build: nil, installedMarker: nil))
check("other bundle proxy rejected", !BSInstalledProxyPolicy.accepts(requested: "app.id", actual: "other.id", path: "/Applications/Other.app", version: "1", build: nil, installedMarker: true))
check("proxy path alone rejected", !BSInstalledProxyPolicy.accepts(requested: "app.id", actual: "app.id", path: "/Applications/App.app", version: nil, build: nil, installedMarker: nil))
check("non-app URL rejected", !BSInstalledProxyPolicy.accepts(requested: "app.id", actual: "app.id", path: "/tmp/placeholder", version: "1", build: nil, installedMarker: true))
check("returned filtered list does not establish absence", !BSInstalledProxyPolicy.canEstablishAbsence(listAnswered: true, selectorAvailable: true))
check("missing selector does not establish absence", !BSInstalledProxyPolicy.canEstablishAbsence(listAnswered: true, selectorAvailable: false))
check("idle exact signed offers action not truth", BSStoreInstallPolicy.canAttemptOpen(signedIdentifier: "app.id", active: false))
check("unsigned offering cannot offer launch", !BSStoreInstallPolicy.canAttemptOpen(signedIdentifier: nil, active: false))
check("empty signed identifier cannot offer launch", !BSStoreInstallPolicy.canAttemptOpen(signedIdentifier: "", active: false))
check("active update cannot offer launch attempt", !BSStoreInstallPolicy.canAttemptOpen(signedIdentifier: "app.id", active: true))
var launched: [String] = []
var fallbackCount = 0
for accepted in [true, false] {
    let fallback = BSStoreInstallPolicy.needsInstallPreview(signedIdentifier: "effective.id", active: false) { id in
        launched.append(id)
        return accepted
    }
    if fallback { fallbackCount += 1 }
    check("accepted BOOL controls preview", fallback == !accepted)
}
check("launcher gets effective signed ID once per tap", launched == ["effective.id", "effective.id"])
check("only refused launch presents preview", fallbackCount == 1)
for (id, active): (String?, Bool) in [(nil, false), ("", false), ("effective.id", true)] {
    let fallback = BSStoreInstallPolicy.needsInstallPreview(signedIdentifier: id, active: active) { _ in
        fatalError("Ineligible action must never launch")
    }
    check("ineligible action neither launches nor installs", !fallback)
}
check("exact offering matches", BSStoreInstallPolicy.matches(repositoryURL: "a", appID: "id", version: "1", downloadURL: "ipa", expectedRepositoryURL: "a", expectedAppID: "id", expectedVersion: "1", expectedDownloadURL: "ipa"))
check("other source cannot offer Install", !BSStoreInstallPolicy.matches(repositoryURL: "b", appID: "id", version: "1", downloadURL: "ipa", expectedRepositoryURL: "a", expectedAppID: "id", expectedVersion: "1", expectedDownloadURL: "ipa"))
check("other variant cannot offer Install", !BSStoreInstallPolicy.matches(repositoryURL: "a", appID: "id", version: "1", downloadURL: "other", expectedRepositoryURL: "a", expectedAppID: "id", expectedVersion: "1", expectedDownloadURL: "ipa"))
check("old version cannot offer Install", !BSStoreInstallPolicy.matches(repositoryURL: "a", appID: "id", version: "0", downloadURL: "ipa", expectedRepositoryURL: "a", expectedAppID: "id", expectedVersion: "1", expectedDownloadURL: "ipa"))
check("missing provenance cannot match", !BSStoreInstallPolicy.matches(repositoryURL: nil, appID: "id", version: "1", downloadURL: "ipa", expectedRepositoryURL: "a", expectedAppID: "id", expectedVersion: "1", expectedDownloadURL: "ipa"))
'''
with tempfile.TemporaryDirectory(prefix='storefront-state-') as temp:
    source = Path(temp) / 'main.swift'
    source.write_text('import Foundation\n' + policy + tests)
    binary = Path(temp) / 'test'
    subprocess.run(['swiftc', str(source), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
