#!/usr/bin/env python3
"""Run exact production metadata bodies with UIKit in a booted iOS simulator.

No project build, certificate, signer, executable patching, or package installation.
Usage: python3 -I tests/run_synthetic_package_mutation_tests.py --udid UUID
Artifacts are retained in the printed temporary directory for plist/PNG inspection.
"""
from pathlib import Path
import argparse
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def declaration(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth, end = 1, opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


def harness():
    handler = (ROOT / "BatSign/Utilities/Handlers/SigningHandler.swift").read_text()
    # Keep the metadata orchestration verbatim, stopping before removal/injection/signing.
    modify = handler[handler.index("func modify() async throws {"):handler.index("\n\t\tif !_options.removeFiles.isEmpty")]
    methods = [declaration(handler, marker) for marker in [
        "private func _modifyDict(using infoDictionary: NSMutableDictionary, with options:",
        "private func _modifyDict(using infoDictionary: NSMutableDictionary, for image:",
        "private func _modifyLocalesForName(", "private func _modifyPluginIdentifiers(",
        "private func _enumerateFiles(",
    ]]
    options = (ROOT / "BatSign/Backend/Options/SigningOptions.swift").read_text()
    config = declaration((ROOT / "BatSign/Backend/Observable/TweakLibraryModels.swift").read_text(),
                         "struct TweakInjectionConfiguration:")
    custom = declaration((ROOT / "BatSign/Views/Sources/Apps/Detail/InstallCustomization.swift").read_text(),
                         "struct BSInstallCustomization:")
    resize = (ROOT / "NimbleKit/Sources/NimbleExtensions/UIImage/UIImage+resize.swift").read_text()
    bundle = (ROOT / "NimbleKit/Sources/NimbleExtensions/Bundle/Bundle+keys.swift").read_text()
    return r'''
import Foundation
import UIKit
import ImageIO
extension String { static func localized(_ value: String) -> String { value } }
enum ASRepository { struct App { var currentName: String; var id: String?; var currentUniqueId: String } }
enum SigningFileHandlerError: Error { case appNotFound, infoPlistNotFound }
''' + "\n".join([options, config, custom, resize, bundle]) + r'''
final class MetadataHarness {
 let _fileManager = FileManager.default
 var _options: Options
 var _movedAppPath: URL?
 var appIcon: UIImage?
 func onStage(_ stage: Stage) {}
 enum Stage { case modifying }
 // Optional callback mirrors production; no stage side effects.
 init(_ path: URL, _ options: Options, _ icon: UIImage? = nil) {
  _movedAppPath = path; _options = options; appIcon = icon
 }
''' + modify.replace("onStage?(.modifying)", "onStage(.modifying)") + "\n}\n" + "\n".join(methods) + r'''
}
@main struct PackageMutationTests {
 static var failures: [String] = []
 static var checks = 0
 static let fm = FileManager.default
 static func expect(_ value: Bool, _ message: String) {
  checks += 1
  if !value { failures.append(message); if failures.count <= 25 { print("FAIL: " + message) } }
 }
 static func write(_ dictionary: [String: Any], _ url: URL, format: PropertyListSerialization.PropertyListFormat = .xml) throws {
  try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
  try PropertyListSerialization.data(fromPropertyList: dictionary, format: format, options: 0).write(to: url)
 }
 static func read(_ url: URL) throws -> [String: Any] {
  try PropertyListSerialization.propertyList(from: Data(contentsOf: url), options: [], format: nil) as! [String: Any]
 }
 static func fixture(_ work: URL, _ name: String) throws -> URL {
  let app = work.appendingPathComponent(name + ".app")
  try write(["CFBundleIdentifier": "app.original", "CFBundleName": "Original",
   "CFBundleDisplayName": "Original", "CFBundleExecutable": "Synthetic",
   "CFBundleVersion": "1", "CFBundleDevelopmentRegion": "en", "CFBundlePackageType": "APPL",
   "CFBundleIcons": ["CFBundlePrimaryIcon": ["CFBundleIconName": "OldAsset", "CFBundleIconFiles": ["OldIcon"]]]], app.appendingPathComponent("Info.plist"))
  try write(["CFBundleName": "Localized internal", "CFBundleDisplayName": "Localized visible", "NSCameraUsageDescription": "Keep camera text"], app.appendingPathComponent("en.lproj/InfoPlist.strings"))
  try write(["CFBundleName": "Localized name only", "Other": "keep"], app.appendingPathComponent("fr.lproj/InfoPlist.strings"), format: .binary)
  try write(["Other": "keep missing names"], app.appendingPathComponent("de.lproj/InfoPlist.strings"))
  try fm.createDirectory(at: app.appendingPathComponent("es.lproj"), withIntermediateDirectories: true)
  try Data("old icon bytes".utf8).write(to: app.appendingPathComponent("OldIcon.png"))
  try Data("old asset bytes".utf8).write(to: app.appendingPathComponent("Assets.car"))
  try write(["CFBundleIdentifier": "app.original.share", "CFBundleName": "Extension name"], app.appendingPathComponent("PlugIns/Share.appex/Info.plist"))
  try write(["CFBundleIdentifier": "app.original.watch", "WKCompanionAppBundleIdentifier": "app.original"], app.appendingPathComponent("Watch/Watch.app/Info.plist"))
  try write(["CFBundleIdentifier": "app.original.watch.extension", "NSExtension": ["NSExtensionAttributes": ["WKAppBundleIdentifier": "app.original.watch"], "NSExtensionFileProviderDocumentGroup": "group.app.original.docs"]], app.appendingPathComponent("Watch/Watch.app/PlugIns/Watch.appex/Info.plist"))
  return app
 }
 static func png(_ size: CGSize = CGSize(width: 64, height: 64)) -> UIImage {
  let format = UIGraphicsImageRendererFormat(); format.scale = 1
  return UIGraphicsImageRenderer(size: size, format: format).image { context in
   UIColor.systemPurple.setFill(); context.fill(CGRect(origin: .zero, size: size))
  }
 }
 static func checkIcons(_ app: URL, _ info: [String: Any], _ tag: String) throws {
  for (filename, pixels) in [("BSIcon60x60@2x.png", 120), ("BSIcon60x60@3x.png", 180),
                            ("BSIcon76x76@2x~ipad.png", 152), ("BSIcon83.5x83.5@2x~ipad.png", 167)] {
   let path = app.appendingPathComponent(filename)
   expect(fm.fileExists(atPath: path.path), "\(tag) required icon resource \(filename)")
   if let source = CGImageSourceCreateWithURL(path as CFURL, nil),
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
    expect(properties[kCGImagePropertyPixelWidth] as? Int == pixels && properties[kCGImagePropertyPixelHeight] as? Int == pixels,
           "\(tag) exact \(pixels)x\(pixels) pixels")
    expect(CGImageSourceGetType(source) as String? == "public.png", "\(tag) actual PNG encoding")
   }
  }
  for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
   let icons = info[key] as! [String: Any]
   let primary = icons["CFBundlePrimaryIcon"] as! [String: Any]
   expect(primary["CFBundleIconName"] == nil, "\(tag) no nonexistent BSIcon catalog entry")
   let files = primary["CFBundleIconFiles"] as! [String]
   expect(files.contains("BSIcon60x60"), "\(tag) phone icon family referenced")
   if key.hasSuffix("~ipad") {
    expect(files.contains("BSIcon76x76") && files.contains("BSIcon83.5x83.5"), "\(tag) both iPad families referenced")
   }
   for family in files {
    expect(try fm.contentsOfDirectory(atPath: app.path).contains { $0.hasPrefix(family) && $0.hasSuffix(".png") }, "\(tag) referenced \(family) resolves")
   }
  }
 }
 static func main() async throws {
  let work = URL(fileURLWithPath: CommandLine.arguments[1])
  try fm.createDirectory(at: work, withIntermediateDirectories: true)
  // Direct production mutation verifies flag behavior independently of model changes.
  for enabled in [false, true] {
   let app = try fixture(work, "locale-\(enabled)")
   var options = Options.defaultOptions; options.appName = "Chosen name"; options.changeLanguageFilesForCustomDisplayName = enabled
   let before = try Data(contentsOf: app.appendingPathComponent("en.lproj/InfoPlist.strings"))
   try await MetadataHarness(app, options).modify()
   let root = try read(app.appendingPathComponent("Info.plist"))
   expect(root["CFBundleName"] as? String == "Chosen name" && root["CFBundleDisplayName"] as? String == "Chosen name", "root both names")
   if enabled {
    for language in ["en", "fr", "de"] {
     let strings = try read(app.appendingPathComponent("\(language).lproj/InfoPlist.strings"))
     expect(strings["CFBundleName"] as? String == "Chosen name", "\(language) localized CFBundleName")
     expect(strings["CFBundleDisplayName"] as? String == "Chosen name", "\(language) localized CFBundleDisplayName")
    }
    let localized = try read(app.appendingPathComponent("en.lproj/InfoPlist.strings"))
    expect(localized["NSCameraUsageDescription"] as? String == "Keep camera text", "unrelated localization preserved")
    // Fresh bundle only after mutation: avoid Foundation's per-URL metadata cache.
    let bundle = Bundle(url: app)!
    expect(bundle.object(forInfoDictionaryKey: "CFBundleName") as? String == "Chosen name", "Bundle localized name lookup")
    expect(bundle.name == "Chosen name", "production Bundle.name lookup")
   } else {
    expect(try Data(contentsOf: app.appendingPathComponent("en.lproj/InfoPlist.strings")) == before, "disabled locale flag preserves bytes")
    expect(Bundle(url: app)!.name == "Localized visible", "negative control Bundle resolves localized display name")
   }
   expect(!fm.fileExists(atPath: app.appendingPathComponent("es.lproj/InfoPlist.strings").path), "missing strings file not created")
  }
  // All combinations from both source/import model inputs; methods are real, no signer.
  let icon = png(); try icon.pngData()!.write(to: work.appendingPathComponent("UIKit-input.png"))
  for source in [true, false] {
   for mask in 0..<16 {
    let tag = "\(source ? "source" : "import")-\(mask)"
    let app = try fixture(work, tag)
    var value = source ? BSInstallCustomization(app: ASRepository.App(currentName: "Original", id: "app.original", currentUniqueId: tag)) : BSInstallCustomization(name: "Original", bundleIdentifier: "app.original")
    if mask & 1 != 0 { value.appName = " Chosen name \n" }
    if mask & 2 != 0 { value.bundleIdentifier = " app.chosen \n" }
    value.duplicate = mask & 4 != 0
    if mask & 8 != 0 { value.iconData = icon.pngData() }
    let options = value.signingOptions
    let chosenName = mask & 1 != 0 ? "Chosen name" : "Original"
    let chosenID = value.effectiveBundleIdentifier
    let selectedIcon = value.iconData.flatMap(UIImage.init(data:))
    try await MetadataHarness(app, options, selectedIcon).modify()
    let info = try read(app.appendingPathComponent("Info.plist"))
    expect(info["CFBundleName"] as? String == chosenName && info["CFBundleDisplayName"] as? String == chosenName, "\(tag) root names")
    expect(Bundle(url: app)!.name == chosenName, "\(tag) Bundle localized name")
    expect(Bundle(url: app)!.bundleIdentifier == chosenID, "\(tag) Bundle identifier")
    for language in ["en", "fr", "de"] {
     let strings = try read(app.appendingPathComponent("\(language).lproj/InfoPlist.strings"))
     expect(strings["CFBundleName"] as? String == chosenName && strings["CFBundleDisplayName"] as? String == chosenName, "\(tag) \(language) both names")
    }
    let share = try read(app.appendingPathComponent("PlugIns/Share.appex/Info.plist"))
    expect(share["CFBundleIdentifier"] as? String == chosenID + ".share", "\(tag) extension identifier")
    expect(share["CFBundleName"] as? String == "Extension name", "\(tag) extension own name preserved")
    let watch = try read(app.appendingPathComponent("Watch/Watch.app/Info.plist"))
    expect(watch["CFBundleIdentifier"] as? String == chosenID + ".watch", "\(tag) watch identifier")
    expect(watch["WKCompanionAppBundleIdentifier"] as? String == chosenID, "\(tag) watch companion identifier")
    let watchExtension = try read(app.appendingPathComponent("Watch/Watch.app/PlugIns/Watch.appex/Info.plist"))
    let ext = watchExtension["NSExtension"] as! [String: Any]
    let attrs = ext["NSExtensionAttributes"] as! [String: Any]
    expect(attrs["WKAppBundleIdentifier"] as? String == chosenID + ".watch", "\(tag) nested watch link")
    expect(ext["NSExtensionFileProviderDocumentGroup"] as? String == "group." + chosenID + ".docs", "\(tag) file provider link")
    expect(try Data(contentsOf: app.appendingPathComponent("OldIcon.png")) == Data("old icon bytes".utf8), "\(tag) original icon file retained")
    expect(try Data(contentsOf: app.appendingPathComponent("Assets.car")) == Data("old asset bytes".utf8), "\(tag) original catalog retained")
    if selectedIcon != nil { try checkIcons(app, info, tag) }
    else {
     let icons = info["CFBundleIcons"] as! [String: Any]
     expect((icons["CFBundlePrimaryIcon"] as! [String: Any])["CFBundleIconName"] as? String == "OldAsset", "\(tag) nil icon metadata preserved")
     expect(!fm.fileExists(atPath: app.appendingPathComponent("BSIcon60x60@2x.png").path), "\(tag) nil icon creates no resources")
    }
   }
  }
  print("RESULT: \(checks) checks; \(failures.count) failures; 32 source/import option combinations")
  if !failures.isEmpty { exit(1) }
 }
}
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--udid", required=True, help="Already booted simulator UUID (preflight first)")
    args = parser.parse_args()
    work = Path(tempfile.mkdtemp(prefix="batsign-package-mutation-"))
    print(f"ARTIFACTS: {work}", flush=True)
    source = work / "MetadataHarness.swift"
    source.write_text(harness())
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
    binary = work / "metadata-tests"
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", "-swift-version", "5", "-target", "arm64-apple-ios16.0-simulator",
                    "-sdk", sdk, str(source), "-o", str(binary)], check=True, timeout=120)
    # No MCP operation exposes spawning a focused executable. No install or signing.
    result = subprocess.run(["xcrun", "simctl", "spawn", args.udid, str(binary), str(work / "packages"),
                             "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
                            capture_output=True, text=True, timeout=90)
    (work / "runtime.log").write_text(result.stdout + result.stderr)
    print(result.stdout, end="")
    if result.stderr:
        print(result.stderr[-3000:], end="")
    raise SystemExit(result.returncode)


if __name__ == "__main__":
    main()
