#!/usr/bin/env python3
"""Focused shared install model/editor/card tests; no full app build."""
from pathlib import Path
import importlib.util
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
CUSTOM = ROOT / "BatSign/Views/Sources/Apps/Detail/InstallCustomization.swift"
STORE = ROOT / "BatSign/Views/Common/BSStore.swift"
spec = importlib.util.spec_from_file_location(
    "install_regressions", ROOT / "tests/run_install_customization_regression_tests.py")
helpers = importlib.util.module_from_spec(spec)
spec.loader.exec_module(helpers)


class SharedInstallOptionsTests(unittest.TestCase):
    def test_local_identity_initializer_preserves_source_defaults_and_copy_behavior(self):
        source = CUSTOM.read_text()
        self.assertIn("init(name: String, bundleIdentifier: String)", source)
        source_init = helpers.declaration(source, "init(app: ASRepository.App)")
        self.assertIn("self.init(name: app.currentName, bundleIdentifier: app.id ?? \"\")", source_init)
        helpers.run_swift(helpers.model_harness() + '''
var local = BSInstallCustomization(name: "  Local App\\n", bundleIdentifier: " app.local ")
expect(local.appName == "Local App" && local.originalName == "Local App", "trim local name")
expect(local.bundleIdentifier == "app.local" && local.originalBundleIdentifier == "app.local", "trim local ID")
expect(!local.duplicate && local.iconData == nil && local.iconName == nil, "preserve initial options")
expect(local.copySuffix.count == 8 && local.copySuffix.allSatisfy { "0123456789abcdef".contains($0) }, "stable copy suffix format")
let source = BSInstallCustomization(app: ASRepository.App(currentName: " Local App ", id: " app.local ", currentUniqueId: "source"))
expect(source.appName == local.appName && source.originalBundleIdentifier == local.originalBundleIdentifier, "source delegates to local defaults")
let missing = BSInstallCustomization(app: ASRepository.App(currentName: "App", id: nil, currentUniqueId: "missing"))
expect(missing.bundleIdentifier.isEmpty, "missing source ID remains empty")
local.duplicate = true
expect(local.effectiveBundleIdentifier == "app.local.copy" + local.copySuffix, "copy identity")
local.bundleIdentifier = "app.custom"
expect(local.effectiveBundleIdentifier == "app.custom", "explicit ID is retained")
let decoded = try JSONDecoder().decode(BSInstallCustomization.self, from: JSONEncoder().encode(local))
expect(decoded == local, "local choices round trip")
print("PASS: local and source install identity")
''')

    def test_shared_validation_rejects_invalid_names_and_effective_identifiers(self):
        source = CUSTOM.read_text()
        model = helpers.declaration(source, "struct BSInstallCustomization:")
        self.assertIn("var isValid: Bool", model)
        helpers.run_swift(helpers.model_harness() + '''
var local = BSInstallCustomization(name: "Local", bundleIdentifier: "app.local")
expect(local.isValid, "default local identity is valid")
for name in ["", " ", "\\n\\t"] {
 local.appName = name
 expect(!local.isValid, "reject blank name")
}
local.appName = "Local"
for identifier in ["", "app", ".app.local", "app.local.", "app..local", "app.bad_id", "app.éxample", "app.例子", "app.١", "app.a/b", String(repeating: "a", count: 254) + ".b"] {
 local.bundleIdentifier = identifier
 expect(!local.isValid, "reject malformed ID: " + identifier)
}
for identifier in ["app.local", " APP.Local-123 ", String(repeating: "a", count: 253) + ".b"] {
 local.bundleIdentifier = identifier
 expect(local.isValid, "accept valid ID: " + identifier)
}
local = BSInstallCustomization(name: "Long", bundleIdentifier: String(repeating: "a", count: 253) + ".b")
local.duplicate = true
expect(!local.isValid, "effective copy suffix must fit identifier limit")
print("PASS: shared install validation")
''')
        editor = helpers.declaration(source, "struct BSInstallCustomizationView: View")
        self.assertIn("customization.hasValidBundleIdentifier", editor)

    def test_editor_has_local_api_and_source_compatibility(self):
        editor = helpers.declaration(CUSTOM.read_text(), "struct BSInstallCustomizationView: View")
        self.assertNotIn("let app: ASRepository.App", editor)
        self.assertRegex(editor, r"init\(\s*field: BSInstallCustomizationField,")
        self.assertRegex(editor, r"init\(\s*app: ASRepository.App,")
        self.assertIn("self.init(field: field, initialCustomization: initialCustomization, onConfirm: onConfirm)", editor)
        self.assertNotIn("_summaryHeader", editor)
        self.assertNotIn("_optionsCard", editor)
        for token in ['TextField("App Name"', 'TextField("Bundle ID"', 'Toggle("Install as a copy"',
                      'guard validName else', 'guard validBundleIdentifier else', 'BSInstallIconImport.load(url: url)',
                      'loadTransferable(type: BSInstallIconTransfer.self)']:
            self.assertIn(token, editor)

    def test_card_is_shared_and_store_delegates_without_layout_changes(self):
        source = STORE.read_text()
        self.assertIn("struct BSInstallOptionsSummary: View", source)
        summary = helpers.declaration(source, "struct BSInstallOptionsSummary: View")
        self.assertIn('subtitle: String = "Applied when you tap Get"', summary)
        self.assertIn("let onEdit: (BSInstallCustomizationField) -> Void", summary)
        self.assertIn('Button("Edit") { onEdit(field) }', summary)
        self.assertIn('accessibilityLabel("Edit \\(field.title)")', summary)
        self.assertIn('accessibilityIdentifier("install-options-summary")', summary)
        for token in ['Text("Install options")', 'Text(subtitle)', '.font(.headline)', '.font(.footnote)',
                      '.font(.subheadline)', '.font(.subheadline.weight(.medium))',
                      '.font(.subheadline.weight(.semibold))', 'cornerRadius: 18',
                      '.frame(height: 0.5)', '.padding(.leading, 16)', 'if field != .duplicate',
                      '_installOptionRow(.icon', '_installOptionRow(.name',
                      '_installOptionRow(.bundleIdentifier', '_installOptionRow(.duplicate']:
            self.assertIn(token, summary)
        store_summary = helpers.declaration(source, "private var _installOptionsSummary: some View")
        self.assertIn("BSInstallOptionsSummary(customization: customization)", store_summary)
        self.assertIn("activeSheet = .edit(field)", store_summary)
        self.assertNotIn("VStack", store_summary)
        pill = helpers.declaration(source, "struct BSGetPill: View")
        self.assertNotIn("private func _installOptionRow", pill)

    def test_shared_apis_typecheck_against_ios_sdk(self):
        custom, store = CUSTOM.read_text(), STORE.read_text()
        self.assertIn("struct BSInstallOptionsSummary: View", store)
        self.assertIn("init(name: String, bundleIdentifier: String)", custom)
        dependencies = helpers.model_harness().split("struct BSInstallCustomization:")[0] + '''
enum BS { static let danger = Color.red; static func iconRadius(_ size: CGFloat) -> CGFloat { size * 0.225 } }
enum BSStore { static let card = Color.gray; static let separator = Color.gray }
enum BSHaptics { static func tap() {} }
extension View { func bsScreen() -> some View { self } }
'''
        calls = '''
@MainActor func checkSharedAPIs(app: ASRepository.App) {
 let local = BSInstallCustomization(name: "Local", bundleIdentifier: "app.local")
 _ = BSInstallCustomizationView(field: .name, initialCustomization: local) { _ in }
 _ = BSInstallCustomizationView(app: app, field: .icon, initialCustomization: local) { _ in }
 _ = BSInstallOptionsSummary(customization: local) { _ in }
 _ = BSInstallOptionsSummary(customization: local, subtitle: "Applied when you install") { _ in }
}
'''
        with tempfile.TemporaryDirectory(prefix="batsign-shared-options-") as directory:
            work = Path(directory)
            (work / "Dependencies.swift").write_text(dependencies)
            (work / "InstallCustomization.swift").write_text(custom.replace("import AltSourceKit\n", ""))
            (work / "Summary.swift").write_text("import SwiftUI\n" + helpers.declaration(store, "struct BSInstallOptionsSummary: View") + calls)
            sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
            subprocess.run(["xcrun", "swiftc", "-typecheck", "-swift-version", "5", "-target", "arm64-apple-ios16.0-simulator",
                            "-sdk", sdk, str(work / "Dependencies.swift"), str(work / "InstallCustomization.swift"),
                            str(work / "Summary.swift")], check=True, timeout=90)


if __name__ == "__main__":
    unittest.main(verbosity=2)
