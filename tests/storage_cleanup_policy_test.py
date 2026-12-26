"""Run only the pure Swift policy; never import the UI or execute deletion actions."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "BatSign/Views/Settings/Storage/StorageView.swift"

SWIFT_TESTS = r'''
import Foundation

@main struct PolicyTests {
    static func main() {
        func record(_ uuid: String, _ id: String?, _ date: Double?) -> StorageCleanupPolicy.Record {
            .init(uuid: uuid, identifier: id, signDate: date.map(Date.init(timeIntervalSince1970:)))
        }
        let a = record("a", "com.one", 1)
        let b = record("b", "com.two", 2)
        // Fixtures intentionally have identical display names. The policy cannot accept names.
        let displayNames = ["a": "Same App", "b": "Same App"]
        assert(displayNames["a"] == displayNames["b"])
        assert(StorageCleanupPolicy.superseded([a, b]).isEmpty, "distinct bundle IDs must survive identical names")
        assert(StorageCleanupPolicy.duplicates([b], signed: [a]).isEmpty, "imported same-name different-ID app must survive")
        let newer = record("new", "com.one", 3)
        assert(StorageCleanupPolicy.superseded([a, newer]) == ["a"], "same-ID versions keep latest sign date")
        assert(StorageCleanupPolicy.duplicates([newer], signed: [a]) == ["new"], "same bundle ID is a duplicate even if renamed")
        let missing = [record("nil1", nil, 1), record("nil2", nil, 2), record("empty1", "", 1), record("empty2", "", 2)]
        assert(StorageCleanupPolicy.superseded(missing).isEmpty, "missing IDs are independent")
        assert(StorageCleanupPolicy.duplicates(missing, signed: missing).isEmpty, "missing IDs never prove imported duplication")
        assert(StorageCleanupPolicy.key(missing[0]) == StorageCleanupPolicy.key(missing[0]), "UUID fallback must be stable")
        assert(StorageCleanupPolicy.superseded([newer, record("tie", "com.one", 3)]).isEmpty, "ties are preserved")
        assert(StorageCleanupPolicy.superseded([record("unknown", "com.one", nil), newer]) == ["unknown"], "unknown dates sort oldest")
        assert(StorageCleanupPolicy.superseded([record("unknown1", "com.one", nil), record("unknown2", "com.one", nil)]).isEmpty)
        assert(StorageCleanupPolicy.duplicates([record("case", "COM.ONE", 1)], signed: [a]).isEmpty, "identity is exact, not case-folded")
        let root = URL(fileURLWithPath: "/safe/signed", isDirectory: true)
        assert(StorageCleanupPolicy.safeDirectory(root.appendingPathComponent("a"), root: root, uuid: "a") != nil)
        assert(StorageCleanupPolicy.safeDirectory(root, root: root, uuid: "") == nil)
        assert(StorageCleanupPolicy.safeDirectory(root.appendingPathComponent("../other"), root: root, uuid: "../other") == nil)
        assert(StorageCleanupPolicy.safeDirectory(URL(fileURLWithPath: "/safe/other/a"), root: root, uuid: "a") == nil)
        print("PASS: pure cleanup identity/date/path assertions; no deletion APIs executed")
    }
}
'''

class StorageCleanupPolicyTests(unittest.TestCase):
    def test_pure_policy(self):
        text = SOURCE.read_text()
        marker = "// MARK: - Pure cleanup policy"
        self.assertIn(marker, text, "cleanup requires a testable identity-only policy")
        policy = text.split(marker, 1)[1]
        self.assertNotIn("removeItem", policy)
        self.assertNotIn("deleteApp", policy)
        self.assertNotIn("name:", policy)
        self.assertNotIn("installedNames", text)
        self.assertNotIn("Runs the cleanup immediately.", text)
        self.assertIn(".confirmationDialog(", text)
        self.assertEqual(text.count("let victimIDs = victims.map"), 2)
        with tempfile.TemporaryDirectory() as tmp:
            swift = Path(tmp) / "Policy.swift"
            swift.write_text("import Foundation\n" + policy)
            tests = Path(tmp) / "Tests.swift"
            tests.write_text(SWIFT_TESTS)
            binary = Path(tmp) / "policy-tests"
            subprocess.run(["swiftc", str(swift), str(tests), "-o", str(binary)], check=True)
            subprocess.run([str(binary)], check=True)

if __name__ == "__main__":
    unittest.main()
