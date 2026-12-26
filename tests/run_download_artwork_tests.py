#!/usr/bin/env python3
"""Exercise production download/journal artwork metadata without an iOS build."""
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
DOWNLOAD = ROOT / 'BatSign/Backend/Observable/DownloadManager.swift'
BACKGROUND = ROOT / 'BatSign/Utilities/BSBackgroundTasks.swift'


def declaration(source, marker):
    start = source.index(marker)
    opening = source.index('{', start)
    depth, end = 1, opening + 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]


def calls(source, marker):
    """Balanced argument lists, including nested provenance/context expressions."""
    offset = 0
    while (start := source.find(marker, offset)) >= 0:
        opening = start + len(marker) - 1
        depth, end = 1, opening + 1
        while depth:
            depth += (source[end] == '(') - (source[end] == ')')
            end += 1
        yield source[start:end]
        offset = end


background = BACKGROUND.read_text()
journal = background[background.index('/// Work that was in flight'):background.index('\n@MainActor\nfinal class BSBackgroundTasks')]
models = (ROOT / 'BatSign/Backend/Observable/TweakLibraryModels.swift').read_text()
configuration = 'struct TweakInjectionConfiguration:' + models.split('struct TweakInjectionConfiguration:', 1)[1].split('struct TweakLibraryComponent:', 1)[0]
stubs = '''import Foundation
import OSLog
extension String { static func localized(_ value: String) -> String { value } }
extension FileManager { func createDirectoryIfNeeded(at url: URL) throws { try createDirectory(at: url, withIntermediateDirectories: true) } }
enum DownloadManager {
 static let stagingDirectory = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("staging")
 static let legacyStagingDirectory = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("legacy")
}
@MainActor final class BSBackgroundTasks { static let shared = BSBackgroundTasks(); func reconcileJobContinuation() {} }
'''
journal_tests = r'''
@main struct ArtworkTests {
 static func main() throws {
  let root = URL(fileURLWithPath: CommandLine.arguments[1])
  let artwork = "https://catalog.example.test/app-a.png?size=256"
  let object: [String: Any] = ["url": "https://packages.example.test/a.ipa", "transferID": "a", "attempts": 1, "artworkURL": artwork]
  let decoded = try JSONDecoder().decode(BSPendingJob.self, from: JSONSerialization.data(withJSONObject: object))
  let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as! [String: Any]
  guard encoded["artworkURL"] as? String == artwork else { print("FAIL: source app artwork must survive durable job Codable round trip"); exit(1) }
  let old = try JSONDecoder().decode(BSPendingJob.self, from: Data(#"{"url":"https://packages.example.test/old.ipa","transferID":"old","attempts":2}"#.utf8))
  let oldEncoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
  guard oldEncoded["artworkURL"] == nil, old.attempts == 2 else { fatalError("legacy job must default to nil without resetting attempts") }
  let file = root.appendingPathComponent("journal.json")
  try JSONSerialization.data(withJSONObject: ["a": object]).write(to: file)
  let journal = BSJobJournal(fileURL: file)
  _ = journal.noteAttempt(expectedTransferID: "a", expectedSigningUUID: nil)
  guard journal.record(transfer: "a", url: URL(string: object["url"] as! String)!, bundleID: nil, name: nil) else { fatalError("legacy re-record failed") }
  let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: [String: Any]]
  guard saved["a"]?["artworkURL"] as? String == artwork, saved["a"]?["attempts"] as? Int == 2 else { fatalError("recovery re-record must retain artwork and retry budget") }
  print("PASS: production journal artwork Codable round trip, legacy nil, durable recovery retention")
 }
}
'''


def compile_run(work, name, sources, test):
    target = work / (name + '.swift')
    target.write_text('import Foundation\n' + test)
    binary = work / name
    subprocess.run(['swiftc', *map(str, sources), str(target), '-o', str(binary)], check=True)
    subprocess.run([str(binary), str(work)], check=True)


with tempfile.TemporaryDirectory(prefix='batsign-download-artwork-') as directory:
    work = Path(directory)
    journal_file = work / 'Journal.swift'
    journal_file.write_text(stubs + configuration + journal)
    options_file = ROOT / 'BatSign/Backend/Options/SigningOptions.swift'
    compile_run(work, 'journal-tests', [options_file, journal_file], journal_tests)

    # Execute the actual Download declaration and all non-archive constructor
    # expressions, not a reimplementation of their argument forwarding.
    source = DOWNLOAD.read_text()
    download = declaration(source, 'class Download:')
    constructors = list(calls(source, 'Download('))
    constructors = [call for call in constructors if not call.startswith('Download(existing')]
    rebuilt = next(call for call in constructors if 'id: pending.transferID' in call)
    started = next(call for call in constructors if 'id: transferID,' in call)
    adopted = next(call for call in constructors if 'id: pending?.transferID' in call)
    # Function names containing Download( also match the scanner; the exact
    # constructor selections above intentionally distinguish them.
    support = '''import Foundation
import Combine
struct SourceAppProvenance: Equatable {}
struct UpdateSigningContext: Equatable { var target = "original-library-id" }
struct Options: Equatable { var appName = "custom name" }
struct BSPendingJob { var transferID = "job"; var bundleID: String? = "app.custom"; var name: String? = "Custom"; var artworkURL: URL?; var signingOptions: Options?; var signingIconData: Data? }
struct RestoredTask { var taskDescription: String? = "job" }
enum DownloadManager { static func displayName(for url: URL) -> String { url.lastPathComponent } }
'''
    builders = '\nfunc start(_ url: URL, artworkURL: URL?, signingOptions: Options?, signingIconData: Data?) -> Download {\nlet transferID = "job"; let bundleID: String? = "app.custom"; let displayName: String? = "Custom"; let sourceProvenance: SourceAppProvenance? = SourceAppProvenance(); let expectedBytes: Int64 = 123; let updateSigningContext: UpdateSigningContext? = UpdateSigningContext()\nreturn ' + started + '\n}\n'
    builders += '\nfunc rebuild(_ url: URL, pending: BSPendingJob) -> Download { return ' + rebuilt + '\n}\n'
    builders += '\nfunc adopt(_ url: URL, pending: BSPendingJob?) -> Download { let task = RestoredTask(); return ' + adopted + '\n}\n'
    production = work / 'Download.swift'
    production.write_text(support + download + builders)
    compile_run(work, 'download-tests', [production], r'''
@main struct DownloadTests {
 static func main() {
  let url = URL(string: "https://packages.example.test/a.ipa")!
  let artwork = URL(string: "https://catalog.example.test/a.png")!
  let icon = Data([1, 2, 3]); let options = Options()
  let initial = start(url, artworkURL: artwork, signingOptions: options, signingIconData: icon)
  guard initial.artworkURL == artwork, initial.signingIconData == icon, initial.signingOptions == options, initial.updateSigningContext == UpdateSigningContext(), initial.sourceProvenance != nil, initial.declaredBytes == 123, initial.id == "job" else { fatalError("initial constructor lost artwork/customization/context/identity") }
  let pending = BSPendingJob(artworkURL: artwork, signingOptions: options, signingIconData: icon)
  for restored in [rebuild(url, pending: pending), adopt(url, pending: pending)] {
   guard restored.artworkURL == artwork, restored.signingIconData == icon, restored.signingOptions == options, restored.id == "job", restored.bundleID == "app.custom" else { fatalError("recovery constructor lost artwork/customization/identity") }
  }
  guard Download(id: "legacy", url: url).artworkURL == nil, Download(id: "archive", url: url, onlyArchiving: true).artworkURL == nil, adopt(url, pending: nil).artworkURL == nil else { fatalError("unknown artwork must remain nil, never inferred") }
  print("PASS: production Download and initial/callback/adoption constructors retain artwork with customization and update context")
 }
}
''')
    # Execute actual record() with supplied artwork, staging, reload and nil
    # re-record. The optional argument must not alter collision/customization guards.
    compile_run(work, 'record-tests', [options_file, journal_file], r'''
@main struct RecordTests {
 static func main() throws {
  let root = URL(fileURLWithPath: CommandLine.arguments[1]); let file = root.appendingPathComponent("record.json")
  let url = URL(string: "https://packages.example.test/shared.ipa")!
  let artwork = URL(string: "https://catalog.example.test/b.png")!
  var options = Options.defaultOptions; options.appName = "chosen"
  let custom = Data([4, 5, 6]); let journal = BSJobJournal(fileURL: file)
  guard journal.record(transfer: "new", url: url, bundleID: "custom.app", name: "Chosen", signingOptions: options, signingIconData: custom, artworkURL: artwork) else { fatalError("new record refused") }
  journal.stage(transfer: "new", package: root.appendingPathComponent("staging/a.ipa"))
  _ = journal.noteAttempt(expectedTransferID: "new", expectedSigningUUID: nil)
  guard journal.record(transfer: "new", url: url, bundleID: nil, name: nil) else { fatalError("idempotent nil artwork re-record refused") }
  let restored = BSJobJournal(fileURL: file).pending(transferID: "new")!
  guard restored.artworkURL == artwork, restored.signingIconData == custom, restored.signingOptions == options, restored.attempts == 1, restored.localPackagePath != nil else { fatalError("durable stage/retry/re-record lost metadata") }
  let before = try Data(contentsOf: file)
  guard !journal.record(transfer: "new", url: url, bundleID: nil, name: nil, signingIconData: Data([9]), artworkURL: artwork), try Data(contentsOf: file) == before else { fatalError("artwork bypassed customization guard") }
  guard journal.record(transfer: "legacy", url: url, bundleID: nil, name: nil), journal.pending(transferID: "legacy")?.artworkURL == nil else { fatalError("default artwork must be nil") }
  print("PASS: production journal record/stage/retry/reload retains artwork and custom icon; collisions remain guarded")
 }
}
''')

# Verify the unexecuted iOS boundaries forward only the supplied metadata.
source = DOWNLOAD.read_text()
start = declaration(source, 'func startDownload(')
assert re.search(r'artworkURL:\s*URL\?\s*=\s*nil', start), 'startDownload must remain source-compatible'
record = next(calls(start, 'BSJobJournal.shared.record('))
assert 'artworkURL: artworkURL' in record, 'initial durable record drops artwork'
resume = declaration(background, 'private func _resume(')
assert 'artworkURL: pending.artworkURL' in next(calls(resume, 'startDownload(')), 'background refetch drops artwork'
for path, expression in [
    ('BatSign/Views/Common/BSStore.swift', 'app.iconURL'),
    ('BatSign/Views/Sources/Apps/OneViewInstallView.swift', 'app.iconURL'),
    ('BatSign/Views/Sources/Apps/DownloadButtonView.swift', 'app.iconURL'),
    ('BatSign/Views/Sources/Apps/Detail/VersionHistoryView.swift', 'app.iconURL'),
    ('BatSign/Views/Updates/UpdatesView.swift', 'update.artworkURL'),
    ('BatSign/Backend/Observable/AutoUpdateManager.swift', 'update.artworkURL'),
]:
    boundaries = list(calls((ROOT / path).read_text(), '.startDownload('))
    assert boundaries and all(f'artworkURL: {expression}' in call for call in boundaries), f'{path} drops known app artwork'
updates = (ROOT / 'BatSign/Backend/Observable/UpdateManager.swift').read_text()
assert 'artworkURL: remoteApp.iconURL' in next(calls(updates, 'AppUpdate(')), 'updates must use catalog app icon, not repository logo'
print('PASS: initial durable write, background refetch, source/manual/automatic-update boundaries forward supplied app artwork')
