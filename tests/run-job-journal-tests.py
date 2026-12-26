#!/usr/bin/env python3
"""Compile the actual journal declarations, without iOS scheduler dependencies."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / 'BatSign/Utilities/BSBackgroundTasks.swift').read_text()
start = source.index('/// Work that was in flight')
end = source.index('\n@MainActor\nfinal class BSBackgroundTasks')
journal = source[start:end]
models = (root / 'BatSign/Backend/Observable/TweakLibraryModels.swift').read_text()
configuration = 'struct TweakInjectionConfiguration:' + models.split('struct TweakInjectionConfiguration:', 1)[1].split('struct TweakLibraryComponent:', 1)[0]
with tempfile.TemporaryDirectory(prefix='batsign-journal-') as directory:
    work = Path(directory)
    stubs = '''import Foundation
import OSLog
extension String { static func localized(_ value: String) -> String { value } }
extension FileManager {
    func createDirectoryIfNeeded(at url: URL) throws {
        try createDirectory(at: url, withIntermediateDirectories: true)
    }
}
enum DownloadManager {
    static let stagingDirectory = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("staging")
    static let legacyStagingDirectory = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("legacy")
}
@MainActor final class BSBackgroundTasks {
    static let shared = BSBackgroundTasks()
    func reconcileJobContinuation() {}
}
'''
    (work / 'Journal.swift').write_text(stubs + configuration + journal)
    subprocess.run(['swiftc', str(root / 'BatSign/Backend/Options/SigningOptions.swift'), str(work / 'Journal.swift'), str(root / 'tests/JobJournalTests.swift'), '-o', str(work / 'tests')], check=True)
    subprocess.run([str(work / 'tests'), directory], check=True)
