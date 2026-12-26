import Foundation

@main struct BundleFilenameTests {
 static func main() throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("bundle")
  try FileManager.default.createDirectory(at: root.appendingPathComponent("en.lproj"), withIntermediateDirectories: true)
  let info: [String: Any] = ["CFBundleIdentifier":"test.batsign.filenames", "CFBundlePackageType":"BNDL", "CFBundleExecutable":"ActualBinary", "CFBundleIcons":["CFBundlePrimaryIcon":["CFBundleIconFiles":["ActualIcon"]]]]
  try PropertyListSerialization.data(fromPropertyList: info, format:.xml, options:0).write(to:root.appendingPathComponent("Info.plist"))
  try Data("binary".utf8).write(to:root.appendingPathComponent("ActualBinary"))
  try Data("\"CFBundleExecutable\" = \"TranslatedBinary\";".utf8).write(to:root.appendingPathComponent("en.lproj/InfoPlist.strings"))
  guard let bundle=Bundle(url:root) else {fatalError("fixture bundle unavailable")}
  precondition(bundle.exec == "ActualBinary", "filesystem name must not be localized")
  precondition(bundle.iconFileName == "ActualIcon")
  print("PASS raw executable and icon filename lookup with localized InfoPlist fixture")
 }
}
