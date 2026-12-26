#!/usr/bin/env python3
"""Execute production pending-hand-off methods with only iOS dependencies stubbed."""
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
SOURCE = ROOT / 'BatSign/Backend/Observable/AutoSignManager.swift'


def method(source, name):
    start = source.index(name)
    opening = source.index('{', start)
    depth, end = 1, opening + 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]


class PendingMapTests(unittest.TestCase):
    def test_retained_handoffs_are_uuid_owned_executable(self):
        source = SOURCE.read_text()
        self.assertIn('private var _pendingHandOffs:', source,
                      'one optional handoff still overwrites the previous app')
        declarations = source[source.index('\tprivate struct PendingHandOff {'):source.index('\n\t/// The user is back in the app.')]
        swift = '''import Foundation
final class Signed {
    let uuid: String?
    var identifier: String? { uuid }
    init(_ uuid: String?) { self.uuid = uuid }
}
final class ServerInstaller {}
@MainActor final class BSInstallWatcher {
    static let shared = BSInstallWatcher()
    var isFollowing = true
    var progress: Set<String> = []
    func isFollowing(identifier: String) -> Bool { isFollowing }
    func hasSeenSystemProgress(identifier: String) -> Bool { progress.contains(identifier) }
}
@MainActor final class Harness {
    private static var _liveInstallers: [ServerInstaller] = []
''' + declarations + '''
    static func check() {
        let h = Harness()
        let first = ServerInstaller(), second = ServerInstaller()
        _liveInstallers = [first, second]
        let url = URL(string: "https://example.invalid/same")!
        let a = PendingHandOff(url: url, app: Signed("a"), installerID: ObjectIdentifier(first), accepted: false)
        let b = PendingHandOff(url: url, app: Signed("b"), installerID: ObjectIdentifier(second), accepted: false)
        h._storePendingHandOff(a)
        h._storePendingHandOff(b)
        precondition(h._pendingHandOffs.count == 2, "second app lost first handoff")
        precondition(h._pendingHandOff?.id == b.id, "latest compatibility view changed")
        precondition(h._retainedHandOff(uuid: "a")?.id == a.id, "notification selected latest instead of requested UUID")
        precondition(h._retainedHandOff(uuid: "wrong") == nil, "wrong notification selected retained handoff")
        h._pendingHandOffs[a.key]?.isOpening = true
        precondition(h._pendingHandOffs[b.key]?.isOpening == false, "inflight state leaked between apps")
        h._updateHandOff(a, accepted: true)
        precondition(h._pendingHandOffs[a.key]?.accepted == true)
        precondition(h._pendingHandOffs[a.key]?.isOpening == false)
        precondition(h._pendingHandOffs[b.key]?.accepted == false, "callback updated different app")
        precondition(h._oldestRefusedHandOff()?.id == b.id, "accepted app retried instead of oldest refused")
        BSInstallWatcher.shared.progress.insert("b")
        precondition(h._oldestRefusedHandOff() == nil, "progressing app retried")
        BSInstallWatcher.shared.progress.remove("b")
        h._removeHandOffs(installerID: ObjectIdentifier(first))
        precondition(h._pendingHandOffs.count == 1 && h._retainedHandOff(uuid: "b")?.id == b.id)
        precondition(h._oldestRefusedHandOff()?.id == b.id)
        let replacement = PendingHandOff(url: url, app: Signed("b"), installerID: ObjectIdentifier(first), accepted: false)
        h._storePendingHandOff(replacement)
        h._updateHandOff(b, accepted: true)
        precondition(h._pendingHandOffs[replacement.key]?.accepted == false, "late result marked replacement accepted")
        h._removeHandOffs(installerID: ObjectIdentifier(second))
        precondition(h._retainedHandOff(uuid: "b")?.id == replacement.id, "old installer teardown removed replacement")
        BSInstallWatcher.shared.isFollowing = false
        precondition(h._oldestRefusedHandOff() == nil)
        _liveInstallers = []
        precondition(h._retainedHandOff(uuid: "b") == nil, "notification reopened dead server")
        print("PASS UUID routing, independent flags, stale callbacks, conservative watcher routing, matching teardown")
    }
}
@main struct Main { @MainActor static func main() { Harness.check() } }
'''
        with tempfile.TemporaryDirectory(prefix='pending-map-') as tmp:
            path = pathlib.Path(tmp)
            (path / 'Harness.swift').write_text(swift)
            subprocess.run(['xcrun', 'swiftc', '-parse-as-library', str(path / 'Harness.swift'), '-o', str(path / 'test')], check=True)
            subprocess.run([str(path / 'test')], check=True)


if __name__ == '__main__':
    unittest.main(verbosity=2)
