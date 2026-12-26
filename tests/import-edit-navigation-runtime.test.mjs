import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';
import test from 'node:test';

test('restored and queued editors use Activity without replacing the Apps catalog', () => {
  const source = readFileSync(new URL('../BatSign/Views/TabView/TabEnum.swift', import.meta.url), 'utf8');
  const destination = source.slice(source.indexOf('enum BSAppsHubDestination:'), source.indexOf('/// Shared selection'));
  // Legacy editor methods still use standard defaults; remap those within the harness only.
  const coordinator = source.slice(source.indexOf('@MainActor\nfinal class BSTabSelection'))
    .replaceAll('UserDefaults.standard', 'testDefaults');
  assert.match(coordinator, /init\(defaults: UserDefaults, importChoiceFileURL: URL\)/,
    'Use production dependency injection, never rewrite the private initializer');
  const work = mkdtempSync(join(tmpdir(), 'batsign-import-edit-'));
  try {
    const file = join(work, 'main.swift'), binary = join(work, 'check');
    writeFileSync(file, `import Foundation
protocol ObservableObject {}
@propertyWrapper struct Published<Value> { var wrappedValue: Value; init(wrappedValue: Value) { self.wrappedValue = wrappedValue } }
enum TabEnum: String { case apps, activity, settings; static func migrating(_ raw: String) -> TabEnum { TabEnum(rawValue: raw) ?? .apps } }
let suite = "BatSign.NavigationTest." + UUID().uuidString
let testDefaults = UserDefaults(suiteName: suite)!
let queueURL = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("import-choices.json")
${destination}
${coordinator}
@main struct Checks {
 @MainActor static func main() {
  defer { testDefaults.removePersistentDomain(forName: suite) }
  testDefaults.set("apps", forKey: "BatSign.defaultTab")
  testDefaults.set(["first", "second"], forKey: "BatSign.pendingSigningEditIDs")
  let restored = BSTabSelection(defaults: testDefaults, importChoiceFileURL: queueURL)
  precondition(restored.selection == .activity, "restored editor has no mounted Library consumer")
  precondition(restored.appsDestination == .apps, "restored editor displaced Apps catalog")
  precondition(restored.pendingSigningEditIDs == ["first", "second"])
  restored.finishSigningEdit("missing")
  precondition(restored.pendingSigningEditIDs == ["first", "second"])
  restored.finishSigningEdit("first")
  precondition(restored.isSigningEditorPresented)
  restored.finishSigningEdit("second")
  precondition(!restored.isSigningEditorPresented)
  let fresh = BSTabSelection(defaults: testDefaults, importChoiceFileURL: queueURL)
  precondition(fresh.selection == .apps)
  fresh.requestSigningEdit("manual")
  precondition(fresh.selection == .activity, "manual editor must use Activity Library")
  precondition(fresh.appsDestination == .apps, "manual editor replaced Apps catalog")
  fresh.requestSigningEdit("manual")
  precondition(fresh.pendingSigningEditIDs == ["manual"])
  fresh.finishSigningEdit("manual")
  precondition(fresh.appsDestination == .apps)
  precondition(!fresh.isSigningEditorPresented)
  precondition(testDefaults.stringArray(forKey: "BatSign.pendingSigningEditIDs") == [])
  print("PASS: restore, deduplication, missing ownership, editor completion, Apps preservation")
 }
}
`);
    const build = spawnSync('swiftc', ['-parse-as-library', file, '-o', binary], { encoding: 'utf8', timeout: 60000 });
    assert.equal(build.status, 0, build.stderr);
    const run = spawnSync(binary, [work], { encoding: 'utf8', timeout: 15000 });
    assert.equal(run.status, 0, run.stdout + run.stderr);
  } finally { rmSync(work, { recursive: true, force: true }); }
});
