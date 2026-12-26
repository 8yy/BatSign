#!/usr/bin/env python3
"""Extract real install/editor bodies; synthetic metadata, no app build or signing.

Run with python3 -I. Only dependencies/state wrappers are replaced, never
production validation/actions. All metadata and icons are synthetic.
"""
from pathlib import Path
import importlib.util
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
CUSTOM = ROOT / "BatSign/Views/Sources/Apps/Detail/InstallCustomization.swift"
STORE = ROOT / "BatSign/Views/Common/BSStore.swift"
IMPORT = ROOT / "BatSign/Views/Common/BSPendingSignViews.swift"
spec = importlib.util.spec_from_file_location(
    "install_helpers", ROOT / "tests/run_install_customization_regression_tests.py")
helpers = importlib.util.module_from_spec(spec)
spec.loader.exec_module(helpers)


def closure(source, marker):
    """Return the production closure body, excluding its opening/closing braces."""
    value = helpers.declaration(source, marker)
    return value[value.index("{") + 1:-1]


def harness():
    custom, store, imported = CUSTOM.read_text(), STORE.read_text(), IMPORT.read_text()
    base = helpers.model_harness().replace(
        "enum ASRepository { struct App { var currentName: String; var id: String?; var currentUniqueId: String } }",
        """enum ASRepository { struct App {
 var currentName: String; var id: String?; var currentUniqueId: String
 var currentDownloadUrl: URL? = URL(string: "https://example.test/synthetic.ipa")
 var size: Int? = 1; var iconURL: URL? = nil
} }""")
    draft = helpers.declaration(imported, "private struct BSImportedAppChoiceDraft")
    draft = draft.replace("private struct", "struct", 1).replace("UserDefaults.standard", "TestDefaults.value")
    save = closure(custom, 'Button("Save", action:')
    cancel = closure(custom, 'Button("Cancel")')
    original = closure(custom, 'Button("Use Original Icon", role: .destructive)')
    files = closure(custom, ".fileImporter(").split("result in", 1)[1]
    changed = closure(custom, ".onChange(of: customization)").split("updated in", 1)[1]
    imported_editor = imported[imported.index("BSInstallCustomizationView("):]
    confirm = closure(imported_editor, ") { updated in").split("updated in", 1)[1]
    source_confirm = closure(store, "BSInstallCustomizationView(app: app, field: field, initialCustomization: customization)").split("updated in", 1)[1]
    proceed = closure(imported, "proceed: { customization in").split("customization in", 1)[1]
    return base + "\n" + helpers.declaration(custom, "enum BSInstallIconImport") + "\n" + helpers.declaration(custom, "enum BSInstallCustomizationField:") + r'''
struct Imported { var uuid: String?; var name: String?; var identifier: String? }
enum TestDefaults { static var value: UserDefaults! }
enum BSHaptics { static var taps = 0; static func tap() { taps += 1 } }
''' + draft + r'''
struct Editor {
 var field: BSInstallCustomizationField
 var customization: BSInstallCustomization
 var nameError: String?
 var confirmed: BSInstallCustomization?
 var dismissed = false
 var draft: BSImportedAppChoiceDraft
 mutating func onConfirm(_ value: BSInstallCustomization) { confirmed = value }
 mutating func onDraftChange(_ value: BSInstallCustomization?) { draft.updateFocusedCustomization(value) }
 mutating func dismiss() { dismissed = true }
''' + helpers.declaration(custom, "private var validName: Bool").replace("private var", "var", 1) + "\n" + helpers.declaration(custom, "private var validBundleIdentifier: Bool").replace("private var", "var", 1) + "\nmutating func save() {" + save + "}\nmutating func cancel() {" + cancel.replace("onDraftChange?(nil)", "onDraftChange(nil)") + "}\nmutating func useOriginalIcon() {" + original + "}\nmutating func importFile(_ result: Result<[URL], Error>) {" + files + "}\nmutating func changed(_ updated: BSInstallCustomization) {" + changed.replace("onDraftChange?(updated)", "onDraftChange(updated)") + r'''
 }
}
final class DownloadManager {
 var options: Options?; var icon: Data?; var identifier: String?; var name: String?; var calls = 0
 func startDownload(from: URL, id: String, bundleID: String?, displayName: String?, sourceProvenance: Int?, expectedBytes: Int, signingOptions: Options?, signingIconData: Data?, artworkURL: URL?) -> Bool {
  calls += 1; options = signingOptions; icon = signingIconData; identifier = bundleID; name = displayName; return true
 }
}
final class DeviceState { var refreshToken = 0 }
@propertyWrapper final class HarnessState<Value> {
 var wrappedValue: Value
 init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
}
enum BSGetPillSheet { case options; case edit(BSInstallCustomizationField) }
struct SourceBoundary {
 var app: ASRepository.App
 var customization: BSInstallCustomization
 @HarnessState var showingCustomizationError = false
 var activeSheet: BSGetPillSheet?
 let deviceState = DeviceState()
 let downloadManager = DownloadManager()
 func _provenance() -> Int? { nil }
''' + helpers.declaration(store, "private func _startCustomizedDownload(").replace("private func", "func", 1) + "\nmutating func confirm(_ updated: BSInstallCustomization) {" + source_confirm.replace("updated.saveDraft(for: app)", "updated.saveDraft(for: app, defaults: TestDefaults.value)") + r'''
 }
}
final class Selection {
 var isImportPresentationReady = true
 var consumed: [String] = []
 func consumeImportChoice(_ id: String) -> Bool { consumed.append(id); return true }
}
final class AutoSignManager {
 enum Reason { case autoSign }
 static let shared = AutoSignManager()
 var options: Options?; var icon: Data?; var calls = 0
 func enqueueImported(uuid: String, reason: Reason, force: Bool, options: Options?, iconData: Data?) -> Bool {
  calls += 1; self.options = options; icon = iconData; return true
 }
}
struct ImportBoundary {
 var imported: Imported
 var app: Imported?
 var draft: BSImportedAppChoiceDraft
 var acceptedChoiceIDs: Set<String> = []
 var drafts: [String: BSImportedAppChoiceDraft] = [:]
 var choiceRemovalFailed = false
 let selection = Selection()
 mutating func confirm(_ updated: BSInstallCustomization) {
 let app = imported // Sheet's nonoptional app, distinct from prompt presentation.
''' + confirm.replace("UserDefaults.standard", "TestDefaults.value") + "\n}\nmutating func proceed(_ customization: BSInstallCustomization) -> Bool {" + proceed + r'''
 }
}
let suite = "batsign-new-install-matrix-" + UUID().uuidString
TestDefaults.value = UserDefaults(suiteName: suite)!
defer { TestDefaults.value.removePersistentDomain(forName: suite) }
func sourceApp(_ name: String = "Original", _ identifier: String? = "app.original", _ key: String = "source") -> ASRepository.App {
 ASRepository.App(currentName: name, id: identifier, currentUniqueId: key)
}
func localApp(_ name: String = "Original", _ identifier: String? = "app.original", _ key: String = "import") -> Imported {
 Imported(uuid: key, name: name, identifier: identifier)
}
func editor(_ value: BSInstallCustomization, field: BSInstallCustomizationField = .icon, app: Imported = localApp()) -> Editor {
 var draft = BSImportedAppChoiceDraft(app: app)
 draft.customization = value
 draft.editingField = field
 return Editor(field: field, customization: value, draft: draft)
}
func png() -> Data {
 let context = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
 let output = NSMutableData()
 let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)!
 CGImageDestinationAddImage(destination, context.makeImage()!, nil)
 expect(CGImageDestinationFinalize(destination), "synthetic icon")
 return output as Data
}
'''


class SourceImportMatrixTests(unittest.TestCase):
    def run_swift(self, statements):
        with tempfile.TemporaryDirectory(prefix="batsign-source-import-matrix-") as directory:
            work = Path(directory)
            source = work / "main.swift"
            source.write_text(harness() + statements)
            compiled = subprocess.run(["xcrun", "swiftc", str(source), "-o", str(work / "tests")],
                                      capture_output=True, text=True, timeout=90)
            self.assertEqual(compiled.returncode, 0, compiled.stdout + compiled.stderr)
            result = subprocess.run([str(work / "tests")], capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            print(result.stdout.strip())

    def test_all_16_option_combinations_for_both_entry_points(self):
        self.run_swift(r'''
let icon = png()
var cases = 0
for isSource in [true, false] {
 for mask in 0..<16 {
  let app = sourceApp(" Original \n", " app.original ", "matrix-\(mask)")
  let imported = localApp(" Original \n", " app.original ", "matrix-\(mask)")
  var value = isSource ? BSInstallCustomization(app: app) : BSImportedAppChoiceDraft(app: imported).customization
  let suffix = value.copySuffix
  let customName = mask & 1 != 0, customID = mask & 2 != 0, copy = mask & 4 != 0, customIcon = mask & 8 != 0
  if customName { value.appName = " Chosen \n" }
  if customID { value.bundleIdentifier = " app.chosen \n" }
  value.duplicate = copy
  if customIcon { value.iconData = icon; value.iconName = "Custom" }
  let expectedID = customID ? "app.chosen" : copy ? "app.original.copy" + suffix : "app.original"
  expect(value.isValid, "matrix validates \(isSource)/\(mask)")
  expect(value.effectiveBundleIdentifier == expectedID, "effective ID \(mask)")
  for field in [BSInstallCustomizationField.icon, .name, .bundleIdentifier, .duplicate] {
   var edit = editor(value, field: field); edit.save()
   expect(edit.confirmed == value && edit.dismissed, "all four valid focused editors save \(mask)")
  }
  var options: Options?; var receivedIcon: Data?
  if isSource {
   var boundary = SourceBoundary(app: app, customization: BSInstallCustomization(app: app))
   boundary.confirm(value)
   expect(BSInstallCustomization.loadDraft(for: app, defaults: TestDefaults.value) == value, "source confirmed persistence")
   boundary._startCustomizedDownload(boundary.customization)
   expect(boundary.downloadManager.calls == 1 && boundary.downloadManager.identifier == expectedID, "source export")
   options = boundary.downloadManager.options; receivedIcon = boundary.downloadManager.icon
  } else {
   var boundary = ImportBoundary(imported: imported, app: imported, draft: BSImportedAppChoiceDraft(app: imported))
   boundary.confirm(value)
   expect(BSImportedAppChoiceDraft(app: imported).customization == value, "import confirmed persistence")
   expect(boundary.draft.focusedCustomization == nil && boundary.draft.editingField == nil, "confirmed import clears focus")
   expect(boundary.proceed(boundary.draft.customization), "import admitted")
   options = AutoSignManager.shared.options; receivedIcon = AutoSignManager.shared.icon
  }
  expect(options?.appName == (customName ? "Chosen" : "Original"), "displayed name is explicit payload \(mask)")
  expect(options?.appIdentifier == expectedID, "displayed ID is explicit payload \(mask)")
  expect(options?.changeLanguageFilesForCustomDisplayName == true, "explicit name updates localized display names \(mask)")
  expect(receivedIcon == (customIcon ? icon : nil), "icon delivered separately \(mask)")
  expect(options?.post_installAppAfterSigned == true && options?.post_deleteAppAfterSigned == false, "post actions")
  expect(options?.signingOption == .default && options?.ppqProtection == false && options?.dynamicProtection == false, "identity-only snapshot")
  expect(options?.identifiers.isEmpty == true && options?.displayNames.isEmpty == true && options?.injectionFiles.isEmpty == true, "no unrelated options")
  expect(try JSONDecoder().decode(BSInstallCustomization.self, from: JSONEncoder().encode(value)) == value, "model Codable")
  cases += 1
 }
}
print("PASS: 32 source/import exports, all icon/name/ID/copy combinations, whitespace and persistence")
''')

    def test_copy_toggle_and_custom_id_keep_stable_identity(self):
        self.run_swift(r'''
for isSource in [true, false] {
 var value = isSource ? BSInstallCustomization(app: sourceApp()) : BSImportedAppChoiceDraft(app: localApp()).customization
 let suffix = value.copySuffix
 for _ in 0..<3 {
  value.duplicate = true
  expect(value.effectiveBundleIdentifier == "app.original.copy" + suffix, "copy suffix stable")
  value.bundleIdentifier = " app.chosen \n"
  expect(value.effectiveBundleIdentifier == "app.chosen" && value.signingOptions.appIdentifier == "app.chosen", "custom ID wins while copy enabled")
  value.duplicate = false
  expect(value.effectiveBundleIdentifier == "app.chosen", "copy off preserves explicit ID")
  value.bundleIdentifier = " app.original \n"
  expect(value.signingOptions.appIdentifier == "app.original", "restoring original exports displayed ID explicitly")
 }
 value.duplicate = true
 expect(value.copySuffix == suffix, "toggles never regenerate suffix")
}
print("PASS: source/import copy toggle, whitespace, explicit ID precedence and original restoration")
''')

    def test_corrupt_json_and_incomplete_drafts_fall_back_for_both_paths(self):
        self.run_swift(r'''
for data in [Data("not JSON".utf8), Data("{}".utf8), Data(#"{"appName":17}"#.utf8)] {
 TestDefaults.value.set(data, forKey: "BatSign.installCustomization.source")
 TestDefaults.value.set(data, forKey: "BatSign.importCustomization.import")
 let source = BSInstallCustomization.loadDraft(for: sourceApp(), defaults: TestDefaults.value)
 let imported = BSImportedAppChoiceDraft(app: localApp()).customization
 for value in [source, imported] {
  expect(value.appName == "Original" && value.bundleIdentifier == "app.original" && value.isValid, "corrupt fallback")
  expect(!value.duplicate && value.iconData == nil, "fallback resets choices")
 }
}
print("PASS: malformed JSON, missing fields and wrong types recover for source/import")
''')

    def test_icon_import_cancel_save_and_original_are_transactional(self):
        self.run_swift(r'''
let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
let file = root.appendingPathComponent("icon.png")
try png().write(to: file)
for isSource in [true, false] {
 let value = isSource ? BSInstallCustomization(app: sourceApp()) : BSImportedAppChoiceDraft(app: localApp()).customization
 var edit = editor(value)
 edit.importFile(.success([file]))
 expect(edit.customization.iconData != nil && edit.customization.iconName == "Custom", "real Files handler")
 edit.changed(edit.customization)
 expect(edit.draft.focusedCustomization == edit.customization && edit.draft.customization == value, "unsaved icon is focused draft only")
 edit.cancel()
 expect(edit.confirmed == nil && edit.dismissed && edit.draft.focusedCustomization == nil, "Cancel never confirms and clears focus")
 var save = editor(value)
 save.importFile(.success([file])); save.save()
 expect(save.confirmed?.iconData == save.customization.iconData && save.confirmed?.iconName == "Custom" && save.dismissed, "Save confirms selected icon")
 var original = editor(save.confirmed!)
 original.useOriginalIcon(); original.save()
 expect(original.confirmed?.iconData == nil && original.confirmed?.iconName == nil, "Use Original clears icon and label")
 var invalid = editor(save.confirmed!)
 try Data("not an image".utf8).write(to: file)
 invalid.importFile(.success([file]))
 expect(invalid.customization == save.confirmed && invalid.nameError != nil, "invalid import preserves previous icon")
 invalid.importFile(.success([]))
 expect(invalid.customization == save.confirmed, "empty selection preserves icon")
 try png().write(to: file)
}
print("PASS: real Files handler and icon Cancel/Save/original actions for source/import drafts")
''')

    def test_actual_editor_validation_matches_model_for_valid_id_repairs(self):
        self.run_swift(r'''
for isSource in [true, false] {
 var value = isSource ? BSInstallCustomization(app: sourceApp("Original", nil)) : BSImportedAppChoiceDraft(app: localApp("Original", nil)).customization
 expect(!value.isValid, "blank metadata ID initially invalid")
 value.bundleIdentifier = " app.repaired \n"
 var edit = editor(value, field: .bundleIdentifier); edit.save()
 expect(edit.confirmed == value && edit.dismissed, "ID editor repairs missing source/import ID")
 for bad in ["", " \n", "app", "app..bad", "app.bad_id", "app.é"] {
  value.bundleIdentifier = bad
  var invalid = editor(value, field: .bundleIdentifier); invalid.save()
  expect(!value.isValid && !invalid.validBundleIdentifier && invalid.confirmed == nil && !invalid.dismissed, "model/editor reject invalid ID")
 }
}
print("PASS: real model/editor validation parity and missing-ID repair with valid name")
''')

    def test_blank_source_id_does_not_block_unrelated_icon_save(self):
        self.run_swift(r'''
let value = BSInstallCustomization(app: sourceApp("Original", nil))
var edit = editor(value)
edit.customization.iconData = png(); edit.customization.iconName = "Custom"
edit.save()
expect(edit.confirmed?.iconData != nil, "icon Save blocked by missing source ID: " + (edit.nameError ?? "no error"))
print("PASS: icon Save independent of unavailable source metadata")
''')

    def test_blank_source_id_does_not_block_unrelated_name_save(self):
        self.run_swift(r'''
var edit = editor(BSInstallCustomization(app: sourceApp("Original", " \n")), field: .name)
edit.customization.appName = "Chosen"; edit.save()
expect(edit.confirmed?.appName == "Chosen", "name Save blocked by whitespace-only source ID: " + (edit.nameError ?? "no error"))
print("PASS: name Save independent of unavailable source metadata")
''')

    def test_semantically_corrupt_draft_can_be_repaired_one_field_at_a_time(self):
        self.run_swift(r'''
var broken = BSInstallCustomization(app: sourceApp())
broken.appName = " \n"; broken.bundleIdentifier = "app..broken"
let encoded = try JSONEncoder().encode(broken)
TestDefaults.value.set(encoded, forKey: "BatSign.installCustomization.source")
TestDefaults.value.set(encoded, forKey: "BatSign.importCustomization.import")
var blocked: [String] = []
for (path, value) in [("source", BSInstallCustomization.loadDraft(for: sourceApp(), defaults: TestDefaults.value)), ("import", BSImportedAppChoiceDraft(app: localApp()).customization)] {
 var name = editor(value, field: .name); name.customization.appName = "Repaired"; name.save()
 if name.confirmed == nil { blocked.append(path + " name: " + (name.nameError ?? "")) }
 var identifier = editor(value, field: .bundleIdentifier); identifier.customization.bundleIdentifier = "app.repaired"; identifier.save()
 if identifier.confirmed == nil { blocked.append(path + " ID: " + (identifier.nameError ?? "")) }
}
expect(blocked.isEmpty, "focused editors cannot repair decoded invalid draft: " + blocked.joined(separator: "; "))
print("PASS: semantic draft recovery through focused editors")
''')

    def test_source_boundary_rejects_malformed_edited_identity(self):
        self.run_swift(r'''
var value = BSInstallCustomization(app: sourceApp())
value.bundleIdentifier = "app..broken"
expect(!value.isValid, "malformed edited identity rejected by model")
let source = SourceBoundary(app: sourceApp(), customization: value)
source._startCustomizedDownload(value)
expect(source.downloadManager.calls == 0, "source Get admitted malformed ID despite isValid=false; exported=" + (source.downloadManager.options?.appIdentifier ?? "nil"))
print("PASS: source boundary validates edited identity")
''')

    def test_source_error_alert_offers_a_direct_repair_editor(self):
        source = STORE.read_text()
        self.assertIn('@State private var showingCustomizationError = false', source)
        alert = helpers.declaration(source, '.alert("Check install options",')
        self.assertIn('isPresented: $showingCustomizationError', alert)
        self.assertIn('Button("Edit App Name")', alert)
        self.assertIn('activeSheet = .edit(.name)', alert)
        self.assertIn('Button("Edit Bundle ID")', alert)
        self.assertIn('activeSheet = .edit(.bundleIdentifier)', alert)
        self.assertIn('Button("Cancel", role: .cancel)', alert)
        self.assertIn('Text(customization.validationMessage', source)
        summary = helpers.declaration(source, 'struct BSInstallOptionsSummary:')
        self.assertIn('Enter a bundle ID', summary)
        self.assertIn('Enter an app name', summary)

    def test_final_boundaries_reject_incomplete_identity_then_admit_repairs(self):
        self.run_swift(r'''
var cases = 0
for name in ["Original", " \n"] {
 for id in ["app.original", "", " \n", "app..broken"] {
  var value = BSInstallCustomization(app: sourceApp())
  value.appName = name; value.bundleIdentifier = id
  let valid = value.isValid
  let source = SourceBoundary(app: sourceApp(), customization: value)
  source._startCustomizedDownload(value)
  expect(source.downloadManager.calls == (valid ? 1 : 0), "source full-model admission")
  expect(source.showingCustomizationError == !valid, "invalid Get always surfaces an alert")
  expect(source.deviceState.refreshToken == (valid ? 1 : 0), "invalid Get does not trigger download/probe side effects")
  let imported = localApp()
  var boundary = ImportBoundary(imported: imported, app: imported, draft: BSImportedAppChoiceDraft(app: imported))
  let calls = AutoSignManager.shared.calls
  expect(boundary.proceed(value) == valid, "import full-model admission")
  expect(AutoSignManager.shared.calls == calls + (valid ? 1 : 0), "invalid Proceed never enqueues")
  expect(boundary.selection.consumed.isEmpty == !valid, "invalid Proceed never consumes user choice")
  if !valid {
   value.appName = "Repaired"; value.bundleIdentifier = "app.repaired"
   source._startCustomizedDownload(value)
   expect(source.downloadManager.calls == 1 && source.downloadManager.options?.appIdentifier == "app.repaired", "Get admits explicit repair without fabricated ID")
   expect(boundary.proceed(value), "Proceed admits explicit repair")
  }
  cases += 1
 }
}
expect(cases == 8, "boundary matrix count")
print("PASS: 8 complete/incomplete identity cases at both final boundaries plus repair retries")
''')

    def test_all_focused_fields_validate_only_the_selected_field(self):
        self.run_swift(r'''
var cases = 0
for isSource in [true, false] {
 for name in ["Chosen", " \n"] {
  for identifier in ["app.chosen", "app..bad", ""] {
   for copy in [true, false] {
    var value = isSource ? BSInstallCustomization(app: sourceApp()) : BSImportedAppChoiceDraft(app: localApp()).customization
    value.appName = name; value.bundleIdentifier = identifier; value.duplicate = copy
    for field in [BSInstallCustomizationField.icon, .name, .bundleIdentifier, .duplicate] {
     let accepted = field == .icon || (field == .name ? !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : value.hasValidBundleIdentifier)
     var edit = editor(value, field: field); edit.save()
     expect((edit.confirmed == value) == accepted && edit.dismissed == accepted, "focused Save policy \(isSource)/\(field)/\(name)/\(identifier)/\(copy)")
     expect(accepted || edit.nameError != nil, "invalid selected field explains repair")
     cases += 1
    }
   }
  }
 }
}
expect(cases == 96, "focused matrix count")
print("PASS: 96 field-specific Save cases across source/import")
''')

    def test_copy_editor_rejects_overlength_effective_id_without_blocking_icon(self):
        self.run_swift(r'''
for isSource in [true, false] {
 let id = String(repeating: "a", count: 253) + ".b"
 var value = isSource ? BSInstallCustomization(app: sourceApp("Original", id)) : BSImportedAppChoiceDraft(app: localApp("Original", id)).customization
 value.appName = ""; value.duplicate = true
 var copy = editor(value, field: .duplicate); copy.save()
 expect(copy.confirmed == nil && !copy.dismissed && copy.nameError != nil, "copy editor validates suffixed ID length")
 var icon = editor(value); icon.save()
 expect(icon.confirmed == value && icon.dismissed, "icon ignores invalid name and suffixed ID")
}
print("PASS: copy validates effective ID length; icon stays independent")
''')

    def test_explicit_name_controls_locale_flag_without_mutating_defaults(self):
        self.run_swift(r'''
let before = Options.defaultOptions
for name in ["Original", " Chosen \n", " \n"] {
 var value = BSInstallCustomization(app: sourceApp())
 value.appName = name
 let options = value.signingOptions
 let expected = name.trimmingCharacters(in: .whitespacesAndNewlines)
 expect(options.appName == (expected.isEmpty ? nil : expected), "only nonempty displayed name is explicit")
 expect(options.changeLanguageFilesForCustomDisplayName == !expected.isEmpty, "locale policy follows explicit name iff")
}
expect(Options.defaultOptions == before, "snapshot creation never mutates defaults")
print("PASS: explicit-name locale iff and default snapshot isolation")
''')


if __name__ == "__main__":
    unittest.main(verbosity=2)
