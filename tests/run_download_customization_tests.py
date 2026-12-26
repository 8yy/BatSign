#!/usr/bin/env python3
"""Execute actual Swift journal and handoff bodies without an iOS app build."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]

def body(source, marker):
    start = source.index(marker)
    opening = source.index('{', start)
    depth = 1
    index = opening + 1
    while depth:
        depth += (source[index] == '{') - (source[index] == '}')
        index += 1
    return source[start:index]

source = (ROOT / 'BatSign/Utilities/BSBackgroundTasks.swift').read_text()
journal = source[source.index('/// Work that was in flight'):source.index('\n@MainActor\nfinal class BSBackgroundTasks')]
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
# Decode through the actual value type. This initially fails at runtime because
# the production journal silently discards customization keys.
tests = r'''
import Foundation
@main struct Tests {
 static func main() throws {
  let root = URL(fileURLWithPath: CommandLine.arguments[1])
  var options = Options.defaultOptions
  options.appName = "Custom app"
  options.appIdentifier = "app.custom"
  let icon = Data([0, 1, 2, 3])
  var object: [String: Any] = ["url": "https://example.test/a.ipa", "transferID": "a", "attempts": 1]
  object["signingOptions"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(options))
  object["signingIconData"] = icon.base64EncodedString()
  let job = try JSONDecoder().decode(BSPendingJob.self, from: JSONSerialization.data(withJSONObject: object))
  let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(job)) as! [String: Any]
  guard encoded["signingOptions"] != nil, encoded["signingIconData"] as? String == icon.base64EncodedString() else {
   print("FAIL: pending job must retain options and icon across Codable round trip"); exit(1)
  }
  let file = root.appendingPathComponent("journal.json")
  try JSONSerialization.data(withJSONObject: ["a": object]).write(to: file)
  let journal = BSJobJournal(fileURL: file)
  _ = journal.noteAttempt(expectedTransferID: "a", expectedSigningUUID: nil)
  journal.record(transfer: "a", url: URL(string: object["url"] as! String)!, bundleID: nil, name: nil)
  let roundTrip = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: [String: Any]]
  guard roundTrip["a"]?["signingIconData"] as? String == icon.base64EncodedString() else { fatalError("re-record lost icon") }
  let old = try JSONDecoder().decode(BSPendingJob.self, from: Data(#"{"url":"https://example.test/old.ipa","transferID":"old","attempts":2}"#.utf8))
  guard old.attempts == 2 else { fatalError("legacy retry budget changed") }
  let bounded = BSJobJournal(fileURL: root.appendingPathComponent("bounded.json"))
  guard !bounded.record(transfer: "too-big", url: URL(string: "https://example.test/b.ipa")!, bundleID: nil, name: nil, signingOptions: options, signingIconData: Data(count: BSPendingJob.maximumIconBytes + 1)) else { fatalError("oversize icon accepted") }
  var large = options; large.appName = String(repeating: "x", count: BSPendingJob.maximumOptionsBytes + 1)
  guard !bounded.record(signing: "too-big", name: nil, signingOptions: large) else { fatalError("oversize options accepted") }
  guard bounded.pending == nil else { fatalError("invalid request mutated journal") }
  guard bounded.record(signing: "sign", name: "Custom", signingOptions: options, signingIconData: icon) else { fatalError("valid signing snapshot refused") }
  let signing = BSJobJournal(fileURL: root.appendingPathComponent("bounded.json")).pending!
  guard signing.signingOptions == options, signing.signingIconData == icon else { fatalError("signing snapshot lost choices") }
  let failed = BSJobJournal(fileURL: root.appendingPathComponent("missing-parent/fail.json"))
  guard !failed.record(transfer: "failed", url: URL(string: "https://example.test/f.ipa")!, bundleID: nil, name: nil, signingOptions: options, signingIconData: icon), failed.pending == nil else { fatalError("failed persistence admitted transfer") }
  guard journal.record(signing: "concurrent-sign", name: "Signing", signingOptions: options, signingIconData: icon) else { print("FAIL: concurrent transfer blocked durable signing admission"); exit(1) }
  guard journal.pending(transferID: "a")?.attempts == 2 else { fatalError("signing admission changed transfer") }
  _ = journal.noteAttempt(expectedTransferID: "concurrent-sign", expectedSigningUUID: "concurrent-sign")
  guard journal.record(signing: "concurrent-sign", name: "Renamed", signingOptions: options, signingIconData: icon), journal.pending(transferID: "concurrent-sign")?.attempts == 1 else { fatalError("idempotent signing admission reset attempts") }
  guard journal.record(signing: "second-sign", name: nil), journal.pendingJobs.count == 3 else { fatalError("distinct signing admission replaced map") }
  guard !journal.record(signing: "a", name: nil), journal.pending(transferID: "a")?.signingUUID == nil else { fatalError("signing stole transfer key") }
  var changed = options; changed.appName = "Different"
  let before = try Data(contentsOf: file)
  guard !journal.record(signing: "concurrent-sign", name: nil, signingOptions: changed, signingIconData: icon), !journal.record(signing: "concurrent-sign", name: nil, signingOptions: options, signingIconData: Data([9])), !journal.record(signing: "concurrent-sign", name: nil) else { fatalError("different customization reused signing key") }
  guard try Data(contentsOf: file) == before else { fatalError("rejected customization changed durable state") }
  let loaded = BSJobJournal(fileURL: file)
  guard loaded.pendingJobs.count == 3, loaded.pending(transferID: "concurrent-sign")?.attempts == 1 else { fatalError("keyed signing recovery lost state") }
  let collisionFile = root.appendingPathComponent("collision.json")
  let collision = BSPendingJob(url: "", transferID: "claimed", signingUUID: "different-signing-owner")
  try JSONEncoder().encode(["claimed": collision]).write(to: collisionFile)
  guard !BSJobJournal(fileURL: collisionFile).record(signing: "claimed", name: nil) else { fatalError("signing stole another signing owner") }
  guard !failed.record(signing: "failed-sign", name: nil, signingOptions: options), failed.pending == nil else { fatalError("failed signing write mutated memory") }
  print("PASS: journal customization, bounds, write failures, concurrent keyed signing, retry preservation and collision refusal")
 }
}
'''
with tempfile.TemporaryDirectory(prefix='download-customization-') as directory:
    work = Path(directory)
    (work / 'Journal.swift').write_text(stubs + configuration + journal)
    (work / 'Tests.swift').write_text(tests)
    subprocess.run(['swiftc', str(ROOT / 'BatSign/Backend/Options/SigningOptions.swift'), str(work / 'Journal.swift'), str(work / 'Tests.swift'), '-o', str(work / 'tests')], check=True)
    subprocess.run([str(work / 'tests'), directory], check=True)
    subprocess.run(['swiftc', str(ROOT / 'BatSign/Backend/Options/SigningOptions.swift'), str(work / 'Journal.swift'), str(ROOT / 'tests/JobJournalTests.swift'), '-o', str(work / 'existing-tests')], check=True)
    isolated = work / 'existing-state'
    isolated.mkdir()
    subprocess.run([str(work / 'existing-tests'), str(isolated)], check=True)

importer = (ROOT / 'BatSign/Utilities/Handlers/AppFileHandler.swift').read_text()
handoff = '''import Foundation
struct Download { var id = "transfer"; var signingOptions: Options?; var signingIconData: Data?; var updateSigningContext: Int? }
@MainActor final class AutoSignManager {
 enum Reason { case autoSign, autoUpdate }
 static let shared = AutoSignManager()
 var isAutoSignEnabled = true
 var receivedOptions: Options?; var receivedIcon: Data?
 func enqueueImported(uuid: String, reason: Reason = .autoSign, batch: Int? = nil, force: Bool = false, options: Options? = nil, iconData: Data? = nil, updateContext: Int? = nil) -> Bool { receivedOptions = options; receivedIcon = iconData; return true }
}
@MainActor final class BSBulkSign {
 static let shared = BSBulkSign(); var waiting = false; var claimed = false
 struct Claim { var batch = 1; var itemID = "item" }
 func isWaiting(for id: String) -> Bool { waiting }
 func claim(transferID: String) -> Claim? { claimed ? Claim() : nil }
 func markFailed(_ id: String, reason: String) {}
 func preserveCustomization(itemID: String, uuid: String, options: Options?, iconData: Data?, updateContext: Int?) -> Bool { true }
}
@MainActor final class BSPendingSign {
 static let shared = BSPendingSign(); var enabled = false
 var receivedOptions: Options?; var receivedIcon: Data?
 func collect(uuid: String, name: String, identifier: String?, options: Options? = nil, iconData: Data? = nil, updateContext: Int? = nil) -> Bool { receivedOptions = options; receivedIcon = iconData; return enabled }
}
enum LiveStatus { static func end(appID: String) {} }
@MainActor final class Harness {
 var _download: Download?; var _transferID: String? { _download?.id }
 var _signingOptions: Options? { _download?.signingOptions }; var _signingIconData: Data? { _download?.signingIconData }
 init(_ download: Download) { _download = download }
 func _autoSignRefused(name: String, id: String, reason: String) { fatalError(reason) }
'''
handoff += body(importer, 'private func _collectOrEnqueue(').replace('private func', 'func', 1)
handoff += '\n' + body(importer, 'private func _enqueueOrFail(').replace('private func', 'func', 1) + '\n}\n'
handoff += '''
@main struct HandoffTests {
 @MainActor static func main() {
  var options = Options.defaultOptions; options.appName = "Chosen name"
  let icon = Data([1, 2, 3])
  let handler = Harness(Download(signingOptions: options, signingIconData: icon))
  handler._enqueueOrFail(uuid: "a", reason: .autoSign, name: "A", id: "transfer")
  guard AutoSignManager.shared.receivedOptions == options, AutoSignManager.shared.receivedIcon == icon else { print("FAIL: ordinary enqueue dropped options/icon"); exit(1) }
  BSBulkSign.shared.claimed = true
  handler._enqueueOrFail(uuid: "a", reason: .autoSign, name: "A", id: "transfer")
  guard AutoSignManager.shared.receivedOptions == options, AutoSignManager.shared.receivedIcon == icon else { fatalError("bulk enqueue dropped options/icon") }
  BSBulkSign.shared.claimed = false; BSPendingSign.shared.enabled = true
  handler._collectOrEnqueue(uuid: "a", reason: .autoSign, name: "A", id: "transfer", identifier: nil)
  guard BSPendingSign.shared.receivedOptions == options, BSPendingSign.shared.receivedIcon == icon else { fatalError("collect dropped options/icon") }
  print("PASS: actual ordinary, bulk and collect import handoff bodies retain customization")
 }
}
'''
with tempfile.TemporaryDirectory(prefix='download-handoff-') as directory:
    work = Path(directory)
    (work / 'Journal.swift').write_text(stubs + configuration + journal)
    (work / 'Handoff.swift').write_text(handoff)
    subprocess.run(['swiftc', str(ROOT / 'BatSign/Backend/Options/SigningOptions.swift'), str(work / 'Journal.swift'), str(work / 'Handoff.swift'), '-o', str(work / 'tests')], check=True)
    subprocess.run([str(work / 'tests'), directory], check=True)
