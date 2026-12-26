#!/usr/bin/env python3
"""Focused parity regressions; fixtures never use the user's stored tweaks."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
HANDLER = ROOT / 'BatSign/Utilities/Handlers/TweakHandler.swift'
VIEW = ROOT / 'BatSign/Views/Settings/TweakVault/TweakVaultView.swift'


def method(source, marker):
    start = source.index(marker)
    opening = source.index('{', start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]


class TweakVaultParityTests(unittest.TestCase):
    def test_signing_twice_preserves_library_dylib(self):
        source = HANDLER.read_text()
        body = method(source, 'private func _handleDylib(at url: URL) async throws')
        record = method(source, 'private struct InjectedDylib')
        harness = r'''
import Foundation
extension FileManager {
    func createDirectoryIfNeeded(at url: URL) throws { try createDirectory(at: url, withIntermediateDirectories: true) }
}
struct Options {
    enum InjectPath: String { case executable_path = "@executable_path/", rpath = "@rpath/" }
    enum InjectFolder: String { case root = "", frameworks = "Frameworks/" }
}
struct TweakInjectionConfiguration { var useCustomSettings = false; var extensionTargetBundleIdentifiers: [String]? = nil }
enum TweakHandlerError: Error { case missingFile(String), destinationAlreadyExists(String), pathRewriteFailed(file: String), injectionFailed(file: String, target: String) }
enum BatSignEngine {
    static func changeDylibPath(appExecutable: String, for old: String, with new: String) -> Bool { true }
    static func listDylibs(appExecutable: String) -> [String] { [] }
    static func injectDyLib(appExecutable: String, with path: String) -> Bool { true }
}
final class FixtureHandler {
RECORD
    let _fileManager = FileManager.default
    let _app: URL
    var _injectedDylibLoadPaths = Set<String>()
    private var _injectedDylibNames: [InjectedDylib] = []
    init(app: URL) { _app = app }
    func _configuration(for url: URL) -> TweakInjectionConfiguration? { nil }
    func _injectPath(for config: TweakInjectionConfiguration?) -> Options.InjectPath { .executable_path }
    func _injectFolder(for config: TweakInjectionConfiguration?) -> Options.InjectFolder { .root }
    func _injectsIntoExtensions(_ config: TweakInjectionConfiguration?) -> Bool { false }
METHOD
    func run(_ url: URL) async throws { try await _handleDylib(at: url) }
}
@main struct Runner {
    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let original = root.appendingPathComponent("Reusable.dylib")
        let bytes = Data("fixture-dylib".utf8)
        try bytes.write(to: original)
        for index in 1...2 {
            let app = root.appendingPathComponent("Host\(index).app", isDirectory: true)
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
            let info: [String: Any] = ["CFBundleExecutable": "Host", "CFBundleIdentifier": "test.host\(index)", "CFBundlePackageType": "APPL"]
            let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try plist.write(to: app.appendingPathComponent("Info.plist"))
            try Data().write(to: app.appendingPathComponent("Host"))
            try await FixtureHandler(app: app).run(original)
            guard FileManager.default.fileExists(atPath: original.path) else { fatalError("signing consumed reusable library dylib") }
            guard try Data(contentsOf: original) == bytes else { fatalError("source bytes changed") }
            guard try Data(contentsOf: app.appendingPathComponent("Reusable.dylib")) == bytes else { fatalError("destination bytes differ") }
        }
        print("PASS: two signing sessions preserve source and copy destination")
    }
}
'''.replace('RECORD', record).replace('METHOD', body)
        with tempfile.TemporaryDirectory(prefix='tweak-parity-fixture-') as directory:
            directory = Path(directory)
            swift = directory / 'Fixture.swift'
            swift.write_text(harness)
            executable = directory / 'fixture'
            compile_result = subprocess.run(['swiftc', '-parse-as-library', str(swift), '-o', str(executable)], capture_output=True, text=True)
            self.assertEqual(compile_result.returncode, 0, compile_result.stderr)
            result = subprocess.run([str(executable), str(directory)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_deb_extraction_keeps_original_package(self):
        source = HANDLER.read_text()
        body = method(source, 'private func _handleDeb(at url: URL, baseTmpDir: URL) async throws')
        self.assertIn('let handler = try AR(with: url)', body)
        self.assertNotIn('moveItem(at: url', body)
        self.assertIn('try arFile.content.write(to: outputPath)', body)
        self.assertIn('"data.tar"', body)
        for extension in ['gz', 'xz', 'bz2', 'lzma']:
            self.assertIn('"data.tar.' + extension + '"', body)
        self.assertIn('defer { try? _fileManager.removeItem(at: baseTmpDir) }', source)

    def test_managed_rows_obey_sort_and_target_id_search(self):
        source = VIEW.read_text()
        body = method(source, 'private var _visibleManagedTweaks: [ManagedTweak]')
        self.assertIn('targetBundleIdentifiers.contains', body)
        self.assertIn('switch _sortOrder', body)
        for value in ['case .name:', 'case .newest:', 'case .largest:']:
            self.assertIn(value, body)
        self.assertNotIn('guard !query.isEmpty else { return _libraryStore.tweaks }', body)

    def test_archive_review_lives_on_stable_root(self):
        source = VIEW.read_text()
        root = method(source, 'var body: some View')
        listing = method(source, 'private var list: some View')
        self.assertIn('.sheet(isPresented: $_showArchiveCandidateReview', root)
        self.assertNotIn('.sheet(isPresented: $_showArchiveCandidateReview', listing)


if __name__ == '__main__':
    unittest.main(verbosity=2)
