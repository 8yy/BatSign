#!/usr/bin/env python3
"""Focused production-body tests; no app build or download/queue mutations."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
DETAIL = ROOT / "BatSign/Views/Sources/Apps/Detail/SourceAppsDetailView.swift"
STORE = ROOT / "BatSign/Views/Common/BSStore.swift"
CUSTOM = ROOT / "BatSign/Views/Sources/Apps/Detail/InstallCustomization.swift"


def declaration(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth, end = 1, opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


def run_swift(code, *arguments):
    with tempfile.TemporaryDirectory(prefix="batsign-install-regression-") as directory:
        work = Path(directory)
        source = work / "main.swift"
        source.write_text(code)
        executable = work / "tests"
        subprocess.run(["xcrun", "swiftc", str(source), "-o", str(executable)], check=True)
        subprocess.run([str(executable), *arguments], check=True)


def model_harness():
    models = (ROOT / "BatSign/Backend/Observable/TweakLibraryModels.swift").read_text()
    config = declaration(models, "struct TweakInjectionConfiguration:")
    options = (ROOT / "BatSign/Backend/Options/SigningOptions.swift").read_text()
    return """import Foundation
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import CoreGraphics
extension String { static func localized(_ value: String) -> String { value } }
enum ASRepository { struct App { var currentName: String; var id: String?; var currentUniqueId: String } }
func expect(_ value: Bool, _ message: String) { if !value { print("FAIL: " + message); exit(1) } }
""" + config + "\n" + options + "\n" + declaration(CUSTOM.read_text(), "struct BSInstallCustomization:")


class InstallCustomizationRegressions(unittest.TestCase):
    def test_every_page_get_uses_the_same_binding(self):
        page, pill = DETAIL.read_text(), STORE.read_text()
        calls = [line for line in page.splitlines() if "BSGetPill(" in line]
        self.assertEqual(len(calls), 3, "cover header and both toolbar availability paths")
        self.assertTrue(all("customization: $customization" in call for call in calls),
                        "header and toolbar Get must receive one page-owned binding")
        self.assertIn("@State private var customization: BSInstallCustomization", page)
        self.assertIn("BSInstallCustomization.loadDraft(for: app)", page)
        self.assertIn("customization: Binding<BSInstallCustomization>? = nil", pill)
        self.assertIn("self.sharedCustomization = customization", pill)
        self.assertIn("customization?.wrappedValue ?? BSInstallCustomization.loadDraft(for: app)", pill)
        self.assertIn("_startCustomizedDownload(customization)", pill)
        self.assertIn("updated.saveDraft(for: app)", pill)
        # The production accessor is exercised with real SwiftUI bindings. Only
        # the unmounted local @State backing is replaced by an ordinary value.
        accessor = declaration(pill, "private var customization: BSInstallCustomization")
        accessor = accessor.replace("private var", "var", 1)
        run_swift(model_harness() + """
@propertyWrapper final class HarnessState<Value> {
 var wrappedValue: Value
 init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
}
struct PillHarness {
 let sharedCustomization: Binding<BSInstallCustomization>?
 @HarnessState var localCustomization: BSInstallCustomization
""" + accessor + """
}
final class Page { var value: BSInstallCustomization; init(_ value: BSInstallCustomization) { self.value = value } }
let app = ASRepository.App(currentName: "Original", id: "app.example", currentUniqueId: "binding-test")
let page = Page(BSInstallCustomization(app: app))
let binding = Binding(get: { page.value }, set: { page.value = $0 })
let header = PillHarness(sharedCustomization: binding, localCustomization: page.value)
let toolbar = PillHarness(sharedCustomization: binding, localCustomization: page.value)
var edited = header.customization
edited.appName = "Chosen name"; edited.bundleIdentifier = "app.chosen"; edited.duplicate = true
edited.iconData = Data([1, 2, 3]); edited.iconName = "Custom"
header.customization = edited
expect(toolbar.customization == edited, "already-mounted toolbar sees all header edits")
let recreatedToolbar = PillHarness(sharedCustomization: binding, localCustomization: BSInstallCustomization(app: app))
expect(recreatedToolbar.customization == edited, "toolbar recreation retains page draft and suffix")
var reverse = toolbar.customization; reverse.appName = "Toolbar edit"; toolbar.customization = reverse
expect(header.customization == reverse, "binding is bidirectional")
let standalone = PillHarness(sharedCustomization: nil, localCustomization: BSInstallCustomization(app: app))
standalone.customization = edited
expect(standalone.customization == edited, "standalone Get still owns a mutable local draft")
print("PASS: production shared/local accessor and page wiring")
""")

    def test_bundle_validation_rejects_empty_components_and_non_ascii(self):
        source = CUSTOM.read_text()
        validator = declaration(source, "private var validBundleIdentifier: Bool")
        run_swift(model_harness() + "\nstruct Editor { var customization: BSInstallCustomization\n" +
                  validator.replace("private var", "var", 1) + "\n}\n" + """
let app = ASRepository.App(currentName: "Example", id: "app.example", currentUniqueId: "validation-test")
var draft = BSInstallCustomization(app: app)
for value in [".app.example", "app.example.", "app..example", ".", "..", "app.éxample", "app.例子", "app.١", "app.bad_id", "app.a/b", "app", "", String(repeating: "a", count: 254) + ".b"] {
 draft.bundleIdentifier = value
 expect(!Editor(customization: draft).validBundleIdentifier, "reject invalid bundle ID: " + value)
}
for value in ["app.example", "APP.Example-123", " app.example ", String(repeating: "a", count: 253) + ".b"] {
 draft.bundleIdentifier = value
 expect(Editor(customization: draft).validBundleIdentifier, "accept valid bundle ID: " + value)
}
let longID = String(repeating: "a", count: 253) + ".b"
let longApp = ASRepository.App(currentName: "Long", id: longID, currentUniqueId: "long")
draft = BSInstallCustomization(app: longApp); draft.duplicate = true
expect(!Editor(customization: draft).validBundleIdentifier, "validate effective ID including copy suffix")
print("PASS: production bundle validation matrix")
""")

    def test_per_app_draft_round_trip_preserves_all_choices(self):
        source = CUSTOM.read_text()
        self.assertTrue("static func loadDraft(" in source, "shared page must reuse per-app draft persistence")
        self.assertIn("func saveDraft(", source)
        run_swift(model_harness() + """
let suite = "batsign-install-test-" + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }
let app = ASRepository.App(currentName: "Original", id: "app.example", currentUniqueId: "one")
let other = ASRepository.App(currentName: "Other", id: "app.other", currentUniqueId: "two")
var draft = BSInstallCustomization.loadDraft(for: app, defaults: defaults)
draft.appName = "Chosen"; draft.bundleIdentifier = "app.chosen"; draft.duplicate = true
draft.iconData = Data([0, 1, 2]); draft.iconName = "Custom"
draft.saveDraft(for: app, defaults: defaults)
expect(BSInstallCustomization.loadDraft(for: app, defaults: defaults) == draft, "retain all draft fields and copy suffix")
expect(BSInstallCustomization.loadDraft(for: other, defaults: defaults).appName == "Other", "drafts remain per app")
defaults.set(Data("invalid JSON".utf8), forKey: "BatSign.installCustomization.one")
expect(BSInstallCustomization.loadDraft(for: app, defaults: defaults).appName == "Original", "malformed draft falls back safely")
print("PASS: real per-app UserDefaults draft round trip and corrupt fallback")
""")

    def test_icon_import_is_scoped_bounded_and_normalized(self):
        source = CUSTOM.read_text()
        self.assertTrue("enum BSInstallIconImport" in source, "icon import needs one bounded decoder for Files and Photos")
        helper = declaration(source, "enum BSInstallIconImport")
        self.assertIn("startAccessingSecurityScopedResource()", helper)
        self.assertIn("defer", helper)
        self.assertIn("stopAccessingSecurityScopedResource()", helper)
        self.assertIn("BSInstallIconImport.load(url: url)", source)
        self.assertIn("BSInstallIconImport.load(url: received.file)", source)
        self.assertIn("loadTransferable(type: BSInstallIconTransfer.self)", source)
        self.assertNotIn("loadTransferable(type: Data.self)", source)
        self.assertNotIn("Data(contentsOf:", helper, "read only a bounded amount, not entire arbitrary files")
        run_swift("""import Foundation
import ImageIO
import UniformTypeIdentifiers
import CoreGraphics
func expect(_ value: Bool, _ message: String) { if !value { print("FAIL: " + message); exit(1) } }
""" + helper + """
let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
func makePNG(_ size: Int) -> Data {
 let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
 let data = NSMutableData()
 let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
 CGImageDestinationAddImage(destination, context.makeImage()!, nil)
 expect(CGImageDestinationFinalize(destination), "fixture PNG encoding")
 return data as Data
}
let file = root.appendingPathComponent("icon.png")
try makePNG(2048).write(to: file)
let normalized = BSInstallIconImport.load(url: file)
expect(normalized != nil, "read a local non-security-scoped valid image")
let decoded = CGImageSourceCreateWithData(normalized! as CFData, nil)!
let properties = CGImageSourceCopyPropertiesAtIndex(decoded, 0, nil)! as NSDictionary
expect((properties[kCGImagePropertyPixelWidth] as! Int) <= 1024, "bound decoded width")
expect((properties[kCGImagePropertyPixelHeight] as! Int) <= 1024, "bound decoded height")
expect(CGImageSourceGetType(decoded) as String? == UTType.png.identifier, "normalize output to PNG")
// Patch the SOF dimensions in a small JPEG: exercise metadata rejection
// without allocating the advertised huge raster.
let jpeg = NSMutableData()
let jpegDestination = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(jpegDestination, CGImageSourceCreateImageAtIndex(decoded, 0, nil)!, nil)
expect(CGImageDestinationFinalize(jpegDestination), "fixture JPEG encoding")
let originalJPEG = [UInt8](jpeg as Data)
let sof = (0..<(originalJPEG.count - 9)).first { originalJPEG[$0] == 0xff && [UInt8(0xc0), 0xc2].contains(originalJPEG[$0 + 1]) }!
for (width, height) in [(20_000, 1), (10_000, 10_000)] {
 var oversized = originalJPEG
 oversized[sof + 5] = UInt8(height >> 8); oversized[sof + 6] = UInt8(height & 255)
 oversized[sof + 7] = UInt8(width >> 8); oversized[sof + 8] = UInt8(width & 255)
 let payload = Data(oversized)
 let source = CGImageSourceCreateWithData(payload as CFData, nil)!
 let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)! as NSDictionary
 expect(metadata[kCGImagePropertyPixelWidth] as? Int == width, "fixture exposes intended oversized metadata")
 try payload.write(to: file)
 expect(BSInstallIconImport.load(url: file) == nil, "reject oversized dimensions/pixel count before decoding")
}
try Data("not an image".utf8).write(to: file)
expect(BSInstallIconImport.load(url: file) == nil, "reject malformed image")
try Data().write(to: file)
expect(BSInstallIconImport.load(url: file) == nil, "reject empty image")
let handle = try FileHandle(forWritingTo: file)
try handle.truncate(atOffset: 10 * 1024 * 1024 + 1); try handle.close()
expect(BSInstallIconImport.load(url: file) == nil, "reject oversized encoded file before decode")
try FileManager.default.removeItem(at: file)
expect(BSInstallIconImport.load(url: file) == nil, "reject missing file")
print("PASS: actual bounded icon decoder, normalization, malformed/empty/oversized/missing files")
""")

    def test_customization_file_typechecks_against_ios_sdk(self):
        # Compile the actual full editor, ImageIO helper and Photos Transferable;
        # only app-specific model/design dependencies are supplied by stubs.
        models = (ROOT / "BatSign/Backend/Observable/TweakLibraryModels.swift").read_text()
        options = (ROOT / "BatSign/Backend/Options/SigningOptions.swift").read_text()
        stubs = """import SwiftUI
import Foundation
extension String { static func localized(_ value: String) -> String { value } }
enum ASRepository {
 struct App {
  var currentName: String; var id: String?; var currentUniqueId: String
  var iconURL: URL?; var subtitle: String?; var developer: String?; var currentVersion: String?
 }
}
enum BS {
 static let danger = Color.red; static let accent = Color.blue; static let cardFill = Color.gray
 static let strokeSoft = Color.gray; static let radiusCard: CGFloat = 16
 static func iconRadius(_ size: CGFloat) -> CGFloat { size / 5 }
}
enum WSSpacing { static let lg: CGFloat = 16; static let md: CGFloat = 12; static let xs: CGFloat = 4; static let cardPadding: CGFloat = 16 }
enum BSHaptics { static func tap() {} }
struct WSAppIcon: View { let url: URL?; let size: CGFloat; let cornerRadius: CGFloat; var body: some View { Color.clear } }
extension View { func bsScreen() -> some View { self } }
"""
        with tempfile.TemporaryDirectory(prefix="batsign-install-ios-check-") as directory:
            work = Path(directory)
            (work / "Dependencies.swift").write_text(stubs + declaration(models, "struct TweakInjectionConfiguration:") + options)
            (work / "InstallCustomization.swift").write_text(CUSTOM.read_text().replace("import AltSourceKit\n", ""))
            sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
            subprocess.run(["xcrun", "swiftc", "-typecheck", "-swift-version", "5", "-target", "arm64-apple-ios16.0-simulator",
                            "-sdk", sdk, str(work / "Dependencies.swift"), str(work / "InstallCustomization.swift")], check=True)

    def test_options_remain_glass_beside_get_and_save_is_plain(self):
        pill, custom = STORE.read_text(), CUSTOM.read_text()
        option_button = pill[pill.index('Image(systemName: "slider.horizontal.3")'):pill.index('.accessibilityIdentifier("install-options-button")')]
        self.assertIn(".bsGlassCapsule(interactive: true)", option_button)
        save = custom[custom.index('Button("Save"'):custom.index('.confirmationDialog("App Icon"')]
        self.assertNotIn("systemImage:", save)
        self.assertNotIn("Label(", save)
        self.assertNotIn(".buttonStyle(.borderedProminent)", save)


if __name__ == "__main__":
    unittest.main(verbosity=2)
