import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

const source = readFileSync(new URL('../BatSign/Views/TabView/TabEnum.swift', import.meta.url), 'utf8');

test('import-choice admission and consumption expose durable Bool acknowledgements', () => {
  assert.match(source, /@discardableResult\s+func requestImportChoice\(_ id: String\) -> Bool/);
  assert.match(source, /@discardableResult\s+func consumeImportChoice\(_ id: String\) -> Bool/);
  assert.match(source, /defaultImportChoiceFileURL/);
});

test('production coordinator persists bounded ordered choices before publication and fails closed', () => {
  const coordinator = source.slice(source.indexOf('@MainActor\nfinal class BSTabSelection'));
  const work = mkdtempSync(join(tmpdir(), 'batsign-import-choice-durable-'));
  try {
    const file = join(work, 'main.swift'), binary = join(work, 'checks');
    writeFileSync(file, `import Foundation
protocol ObservableObject {}
var publicationHook: (([String]) -> Void)?
@propertyWrapper struct Published<Value> {
 var wrappedValue: Value { didSet { if let ids = wrappedValue as? [String] { publicationHook?(ids) } } }
 init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
}
enum TabEnum: String { case apps, activity, settings; static func migrating(_ raw: String) -> TabEnum { TabEnum(rawValue: raw) ?? .apps } }
enum BSAppsHubDestination { case apps, library }
${coordinator}
@main struct Checks {
 @MainActor static func main() throws {
  let fm = FileManager.default
  let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
  let suite = "BatSign.DurableChoiceTests." + UUID().uuidString
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite); publicationHook = nil }
  let key = "BatSign.pendingImportChoiceIDs"
  func url(_ name: String) -> URL { root.appendingPathComponent(name).appendingPathComponent("choices.json") }
  func seed(_ data: Data, at target: URL) throws {
   try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
   try data.write(to: target)
  }
  func ids(_ target: URL) throws -> [String] { try JSONDecoder().decode([String].self, from: Data(contentsOf: target)) }
  let target = url("ordered")
  defaults.set(["first", "second", "first"], forKey: key)
  let queue = BSTabSelection(defaults: defaults, importChoiceFileURL: target)
  precondition(queue.pendingImportChoiceIDs == ["first", "second"], "legacy order/deduplication")
  precondition(try ids(target) == ["first", "second"], "migration is durable")
  publicationHook = { published in precondition((try? ids(target)) == published, "publication preceded durable save") }
  precondition(queue.requestImportChoice("third"))
  precondition(queue.requestImportChoice("third"), "duplicate must acknowledge durable persistence")
  precondition(queue.pendingImportChoiceIDs == ["first", "second", "third"])
  precondition(!queue.requestImportChoice(" \\n\\t"))
  precondition(!queue.requestImportChoice(String(repeating: "x", count: 256)))
  precondition(queue.requestImportChoice(String(repeating: "x", count: 255)))
  precondition(queue.consumeImportChoice(String(repeating: "x", count: 255)))
  precondition(queue.consumeImportChoice("first"))
  precondition(queue.pendingImportChoiceIDs == ["second", "third"])
  precondition(queue.consumeImportChoice("missing"))
  precondition(queue.consumeImportChoice("second"))
  precondition(queue.consumeImportChoice("third"))
  precondition(try ids(target).isEmpty, "empty tombstone must remain")
  publicationHook = nil
  defaults.set(["must-not-resurrect"], forKey: key)
  precondition(BSTabSelection(defaults: defaults, importChoiceFileURL: target).pendingImportChoiceIDs.isEmpty)
  precondition(!queue.consumeImportChoice(" \\t"))
  defaults.removeObject(forKey: key)

  let blocked = url("blocked")
  try fm.createDirectory(at: blocked.deletingLastPathComponent(), withIntermediateDirectories: true)
  try Data("not a directory".utf8).write(to: blocked)
  let corruptCases: [Data] = [Data("{broken".utf8), Data(), Data("[123]".utf8), Data("[\\\"\\\"]".utf8), Data("[\\\"same\\\",\\\"same\\\"]".utf8), try JSONEncoder().encode([String(repeating: "x", count: 256)]), try JSONEncoder().encode((0...4096).map { "id-\\($0)" }), Data(repeating: 32, count: 1024 * 1024 + 1)]
  for (index, bytes) in corruptCases.enumerated() {
   let corruptURL = url("corrupt-\\(index)")
   try seed(bytes, at: corruptURL)
   defaults.set(["legacy-does-not-override-corruption"], forKey: key)
   let corrupt = BSTabSelection(defaults: defaults, importChoiceFileURL: corruptURL)
   precondition(corrupt.pendingImportChoiceIDs.isEmpty)
   precondition(!corrupt.requestImportChoice("new"))
   precondition(!corrupt.consumeImportChoice("new"))
   precondition(try Data(contentsOf: corruptURL) == bytes, "corrupt bytes changed")
  }
  defaults.removeObject(forKey: key)
  let badParent = root.appendingPathComponent("not-a-directory")
  try Data("keep".utf8).write(to: badParent)
  let failed = BSTabSelection(defaults: defaults, importChoiceFileURL: badParent.appendingPathComponent("choices.json"))
  precondition(!failed.requestImportChoice("new"))
  precondition(!failed.consumeImportChoice("new"))
  precondition(failed.pendingImportChoiceIDs.isEmpty)
  precondition(try String(contentsOf: badParent, encoding: .utf8) == "keep")

  let failureURL = url("failure-after-save")
  let failure = BSTabSelection(defaults: defaults, importChoiceFileURL: failureURL)
  precondition(failure.requestImportChoice("held"))
  try fm.moveItem(at: failureURL, to: failureURL.appendingPathExtension("backup"))
  try fm.createDirectory(at: failureURL, withIntermediateDirectories: false)
  precondition(!failure.requestImportChoice("held"), "duplicate cannot acknowledge failed save")
  precondition(!failure.requestImportChoice("new"))
  precondition(!failure.consumeImportChoice("held"))
  precondition(failure.pendingImportChoiceIDs == ["held"], "failed removal changed publication")

  let cappedURL = url("count-limit")
  let maximumIDs = (0..<4096).map { "id-\\($0)" }
  try seed(JSONEncoder().encode(maximumIDs), at: cappedURL)
  let capped = BSTabSelection(defaults: defaults, importChoiceFileURL: cappedURL)
  precondition(capped.pendingImportChoiceIDs == maximumIDs)
  precondition(capped.requestImportChoice("id-0"))
  precondition(!capped.requestImportChoice("overflow"))
  precondition(capped.consumeImportChoice("id-0"))
  precondition(capped.requestImportChoice("replacement"))
  precondition(capped.pendingImportChoiceIDs == Array(maximumIDs.dropFirst()) + ["replacement"])
  precondition(try Data(contentsOf: cappedURL).count <= 1024 * 1024)

  let byteURL = url("byte-limit")
  let largeIDs = (0..<4096).map { "\\($0)-" + String(repeating: "é", count: 245) }
  defaults.set(largeIDs, forKey: key)
  let oversizedLegacy = BSTabSelection(defaults: defaults, importChoiceFileURL: byteURL)
  precondition(oversizedLegacy.pendingImportChoiceIDs.isEmpty)
  precondition(!oversizedLegacy.requestImportChoice("must-not-drop-legacy"))
  precondition(!fm.fileExists(atPath: byteURL.path))
  precondition(defaults.stringArray(forKey: key) == largeIDs)
  print("PASS: migration, order, deduplication, durable publication, replay, tombstone, corruption, failures, count/ID/byte bounds")
 }
}
`.replaceAll('precondition(try ', 'try require(').replaceAll('func ids(_ target: URL)', 'func require(_ condition: Bool, _ message: String = "check failed") { precondition(condition, message) }\n  func ids(_ target: URL)'));
    const build = spawnSync('swiftc', ['-parse-as-library', file, '-o', binary], { encoding: 'utf8', timeout: 60000 });
    assert.equal(build.status, 0, build.stderr);
    const run = spawnSync(binary, [work], { encoding: 'utf8', timeout: 15000 });
    assert.equal(run.status, 0, run.stdout + run.stderr);
    assert.match(run.stdout, /PASS: migration/);
  } finally { rmSync(work, { recursive: true, force: true }); }
});
