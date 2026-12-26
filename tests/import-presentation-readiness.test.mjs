import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

const read = path => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');
const root = read('BatSign/BatSignApp.swift');
const tabs = read('BatSign/Views/TabView/TabEnum.swift');
const views = read('BatSign/Views/Common/BSPendingSignViews.swift');
const editor = read('BatSign/Views/Sources/Apps/Detail/InstallCustomization.swift');
function declaration(source, signature) {
  const start = source.indexOf(signature);
  assert.notEqual(start, -1, `Missing production declaration: ${signature}`);
  const open = source.indexOf('{', start);
  let depth = 1, cursor = open + 1;
  for (; depth && cursor < source.length; cursor++) {
    if (source[cursor] === '{') depth++;
    if (source[cursor] === '}') depth--;
  }
  return source.slice(start, cursor);
}
function runSwift(code) {
  const work = mkdtempSync(join(tmpdir(), 'batsign-presentation-readiness-'));
  try {
    const file = join(work, 'main.swift'), binary = join(work, 'checks');
    writeFileSync(file, code);
    const build = spawnSync('swiftc', ['-parse-as-library', file, '-o', binary], { encoding: 'utf8', timeout: 60000 });
    assert.equal(build.status, 0, build.stderr);
    const run = spawnSync(binary, [work], { encoding: 'utf8', timeout: 15000 });
    assert.equal(run.status, 0, run.stdout + run.stderr);
  } finally { rmSync(work, { recursive: true, force: true }); }
}

test('shared readiness starts false on cold restore and never persists with request queues', () => {
  assert.match(tabs, /@Published var isImportPresentationReady = false/);
  // Keep legacy editor defaults isolated too; queue storage uses explicit production injection.
  const coordinator = declaration(tabs, '@MainActor\nfinal class BSTabSelection')
    .replaceAll('UserDefaults.standard', 'testDefaults');
  assert.match(coordinator, /init\(defaults: UserDefaults, importChoiceFileURL: URL\)/,
    'Keep the production initializer and inject isolated persistence');
  runSwift(`import Foundation
protocol ObservableObject {}
@propertyWrapper struct Published<Value> { var wrappedValue: Value; init(wrappedValue: Value) { self.wrappedValue = wrappedValue } }
enum TabEnum: String { case apps, activity, settings; static func migrating(_ raw: String) -> TabEnum { TabEnum(rawValue: raw) ?? .apps } }
enum BSAppsHubDestination { case apps, library }
let suite = "BatSign.ReadinessTests." + UUID().uuidString
let testDefaults = UserDefaults(suiteName: suite)!
let queueURL = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("import-choices.json")
${coordinator}
@main struct Checks { @MainActor static func main() {
 defer { testDefaults.removePersistentDomain(forName: suite) }
 testDefaults.set(["restored"], forKey: "BatSign.pendingImportChoiceIDs")
 testDefaults.set(true, forKey: "BatSign.isImportPresentationReady")
 let cold = BSTabSelection(defaults: testDefaults, importChoiceFileURL: queueURL)
 precondition(!cold.isImportPresentationReady)
 precondition(cold.pendingImportChoiceIDs == ["restored"])
 cold.isImportPresentationReady = true
 cold.requestImportChoice("new")
 cold.isImportPresentationReady = false
 precondition(cold.pendingImportChoiceIDs == ["restored", "new"])
 precondition(!BSTabSelection(defaults: testDefaults, importChoiceFileURL: queueURL).isImportPresentationReady)
 print("PASS ephemeral readiness and durable requests")
} }
`);
});

test('production root readiness requires appearance, activity, unlock, protected data and completed cover dismissal', () => {
  const update = declaration(root, 'private func _updateImportPresentationReadiness(');
  const dismiss = declaration(root, 'private func _lockPresentationDidDismiss()');
  const recover = declaration(root, 'private func _recoverInboxImportsIfUnlocked()');
  runSwift(`import Foundation
@MainActor final class UIApplication {
 enum State { case active, inactive, background }
 static let shared = UIApplication()
 var applicationState = State.inactive
 var isProtectedDataAvailable = false
}
@MainActor final class BSTabSelection { static let shared = BSTabSelection(); var isImportPresentationReady = false }
@MainActor final class AutoSignManager { static let shared = AutoSignManager(); var retries = 0; func presentPendingInstallOutcomeIfPossible() { retries += 1 } }
@MainActor final class ExternalIPAImport { static let shared = ExternalIPAImport(); var recoveries = 0; func recoverInboxImports() { recoveries += 1 } }
@MainActor final class RootHarness {
 var _hasAppeared = false, _isLocked = false, _lockPresentationPending = false
 ${update.replace('private func', 'func')}
 ${dismiss.replace('private func', 'func')}
 ${recover.replace('private func', 'func')}
}
@main struct Checks { @MainActor static func main() {
 let r = RootHarness(), app = UIApplication.shared, selection = BSTabSelection.shared
 app.applicationState = .active; app.isProtectedDataAvailable = true
 r._recoverInboxImportsIfUnlocked(); precondition(!selection.isImportPresentationReady)
 r._hasAppeared = true; r._isLocked = true; r._lockPresentationPending = true
 r._recoverInboxImportsIfUnlocked(); precondition(!selection.isImportPresentationReady)
 r._isLocked = false
 r._recoverInboxImportsIfUnlocked(); precondition(!selection.isImportPresentationReady, "unlock is not dismissal")
 precondition(ExternalIPAImport.shared.recoveries == 0)
 r._lockPresentationDidDismiss(); precondition(selection.isImportPresentationReady)
 precondition(AutoSignManager.shared.retries == 1)
 r._updateImportPresentationReadiness(); precondition(AutoSignManager.shared.retries == 1, "duplicate callback retried outcomes")
 r._updateImportPresentationReadiness(isActive: false); precondition(!selection.isImportPresentationReady)
 app.applicationState = .background; r._recoverInboxImportsIfUnlocked(); precondition(!selection.isImportPresentationReady)
 app.applicationState = .active; app.isProtectedDataAvailable = false
 r._recoverInboxImportsIfUnlocked(); precondition(!selection.isImportPresentationReady)
 app.isProtectedDataAvailable = true; r._recoverInboxImportsIfUnlocked(); precondition(selection.isImportPresentationReady)
 precondition(AutoSignManager.shared.retries == 2)
 r._hasAppeared = false; r._updateImportPresentationReadiness(); precondition(!selection.isImportPresentationReady)
 print("PASS production root readiness transitions")
} }
`);
});

test('UIKit notifications cover manually hosted roots, protected data, inactivity, and disappearance', () => {
  for (const notification of ['didBecomeActiveNotification', 'willResignActiveNotification', 'didEnterBackgroundNotification', 'protectedDataDidBecomeAvailableNotification', 'protectedDataWillBecomeUnavailableNotification']) {
    assert.ok(root.includes(`UIApplication.${notification}`), `missing ${notification}`);
  }
  assert.match(root, /onDismiss: _lockPresentationDidDismiss/);
  assert.match(root, /\.onDisappear\s*\{\s*_hasAppeared = false\s*_updateImportPresentationReadiness\(\)/);
  assert.match(root, /\.onChange\(of: _isLocked\)/);
  assert.match(root, /AutoSignManager\.shared\.handleBackground\(\)/);
  assert.match(root, /AutoSignManager\.shared\.handleForeground\(\)/);
});

test('production prompt does not present, fetch, or consume while hidden and waits for sheet dismissal before retry', () => {
  const prompt = declaration(views, 'private struct BSImportedAppChoicePrompt: ViewModifier');
  const present = declaration(prompt, 'private func presentNext()');
  const suspend = declaration(prompt, 'private func suspendPresentation()');
  const dismissed = declaration(prompt, 'private func choiceSheetDidDismiss()');
  assert.doesNotMatch(suspend, /consumeImportChoice|enqueueImported|removeAll/);
  runSwift(`import Foundation
@MainActor final class Imported { let uuid: String; init(_ id: String) { uuid = id }; static func fetchRequest() -> NSFetchRequest<Imported> { NSFetchRequest() } }
final class NSFetchRequest<T> { var fetchLimit = 0; var predicate: NSPredicate? }
@MainActor final class Context { var fetches = 0; var apps: [Imported] = [Imported("first")]; func fetch(_ request: NSFetchRequest<Imported>) throws -> [Imported] { fetches += 1; return apps } }
@MainActor final class Storage { static let shared = Storage(); let context = Context() }
@MainActor final class Selection { var isImportPresentationReady = false; var isSigningEditorPresented = false; var pendingImportChoiceIDs = ["first", "second"] }
@MainActor final class PromptHarness {
 let selection = Selection()
 struct BSImportedAppChoiceDraft { init(app: Imported) {} }
 var drafts: [String: BSImportedAppChoiceDraft] = [:]
 var app: Imported?, missingAppID: String?
 var missingApp = false, isChoiceSheetInFlight = false
 ${present.replace('private func', 'func')}
 ${suspend.replace('private func', 'func')}
 ${dismissed.replace('private func', 'func')}
}
@main struct Checks { @MainActor static func main() {
 let p = PromptHarness(), c = Storage.shared.context
 p.presentNext(); precondition(p.app == nil && c.fetches == 0)
 p.selection.isImportPresentationReady = true; p.presentNext()
 precondition(p.app?.uuid == "first" && p.isChoiceSheetInFlight)
 p.selection.isImportPresentationReady = false; p.suspendPresentation()
 precondition(p.app == nil && p.selection.pendingImportChoiceIDs == ["first", "second"])
 p.selection.isImportPresentationReady = true; p.presentNext()
 precondition(p.app == nil && c.fetches == 1, "re-presented during dismissal")
 p.choiceSheetDidDismiss(); precondition(p.app?.uuid == "first")
 p.selection.isSigningEditorPresented = true; p.suspendPresentation(); p.choiceSheetDidDismiss()
 precondition(p.app == nil && p.selection.pendingImportChoiceIDs.count == 2)
 p.selection.isSigningEditorPresented = false; c.apps = []; p.presentNext()
 precondition(p.missingApp && p.missingAppID == "first")
 p.selection.isImportPresentationReady = false; p.suspendPresentation()
 precondition(!p.missingApp && p.selection.pendingImportChoiceIDs.count == 2)
 p.selection.isImportPresentationReady = true; p.presentNext()
 precondition(p.missingApp && p.missingAppID == "first")
 print("PASS production import choice suspension and retry")
} }
`);
});

test('prompt retries readiness changes and guards user actions rather than consuming a hidden request', () => {
  const prompt = declaration(views, 'private struct BSImportedAppChoicePrompt: ViewModifier');
  assert.match(prompt, /\.onChange\(of: selection\.isImportPresentationReady\)/);
  assert.match(prompt, /if ready \{ presentNext\(\) \} else \{ suspendPresentation\(\) \}/);
  assert.match(prompt, /\.sheet\(item: \$app, onDismiss: choiceSheetDidDismiss\)/);
  assert.match(prompt, /proceed: \{ customization in\s*guard selection\.isImportPresentationReady else \{ return false \}/);
  assert.match(prompt, /notNow: \{ deferImportChoice\(imported\) \}/);
  assert.match(prompt, /private func deferImportChoice\(_ imported: Imported\) \{\s*guard selection\.isImportPresentationReady else \{ return \}/);
  assert.match(prompt, /Button\("OK", role: \.cancel\) \{\s*guard selection\.isImportPresentationReady, let id = missingAppID else \{ return \}/);
  assert.doesNotMatch(prompt, /consumeImportChoice\(selection\.pendingImportChoiceIDs\.first/);
});

test('choice removal failures keep presentation and accepted requests do not enqueue twice', () => {
  const prompt = declaration(views, 'private struct BSImportedAppChoicePrompt: ViewModifier');
  assert.match(prompt, /guard selection\.consumeImportChoice\(imported\.uuid \?\? ""\) else/);
  assert.match(prompt, /guard selection\.consumeImportChoice\(id\) else/);
  assert.match(prompt, /if !acceptedChoiceIDs\.contains\(id\)/);
  assert.match(prompt, /acceptedChoiceIDs\.insert\(id\)/);
  assert.match(prompt, /choiceRemovalFailed = true/);
  assert.match(prompt, /The request is still waiting/);
});

test('production draft retains focused edits separately from confirmed options and discards explicit Cancel', () => {
  const draft = declaration(views, 'private struct BSImportedAppChoiceDraft')
    .replaceAll('UserDefaults.standard', 'draftDefaults');
  runSwift(`import Foundation
let draftSuite = "BatSign.DraftTests." + UUID().uuidString
let draftDefaults = UserDefaults(suiteName: draftSuite)!
struct Imported { var uuid: String? = "draft-test"; var name: String? = "Original"; var identifier: String? = "app.original" }
struct BSInstallCustomization: Codable, Equatable { var name: String; var bundleIdentifier: String }
enum BSInstallCustomizationField { case name }
${draft}
@main struct Checks { static func main() {
 defer { draftDefaults.removePersistentDomain(forName: draftSuite) }
 var draft = BSImportedAppChoiceDraft(app: Imported())
 draft.editingField = .name
 draft.updateFocusedCustomization(BSInstallCustomization(name: "Unconfirmed", bundleIdentifier: "app.original"))
 precondition(draft.customization.name == "Original")
 precondition(draft.focusedCustomization?.name == "Unconfirmed")
 let resumed = draft
 precondition(resumed.editingField == .name && resumed.focusedCustomization?.name == "Unconfirmed")
 draft.updateFocusedCustomization(nil)
 precondition(draft.editingField == nil && draft.focusedCustomization == nil)
 precondition(draft.customization.name == "Original")
 print("PASS suspended draft and explicit Cancel")
} }
`);
});

test('focused draft survives suspension with unchanged shared options design and explicit Cancel discards it', () => {
  const sheet = declaration(views, 'private struct BSImportedAppChoiceSheet: View');
  assert.match(views, /@State private var drafts: \[String: BSImportedAppChoiceDraft\] = \[:\]/);
  assert.match(sheet, /@Binding var draft: BSImportedAppChoiceDraft/);
  assert.match(sheet, /onDraftChange: \{ draft\.updateFocusedCustomization\(\$0\) \}/);
  assert.match(sheet, /initialCustomization: draft\.focusedCustomization \?\? customization/);
  assert.match(sheet, /\.sheet\(item: \$editingField\)/);
  assert.match(sheet, /BSInstallOptionsSummary\(/);
  assert.match(sheet, /\.bsFittedSheet\(\)/);
  assert.match(sheet, /\.bsFittedSheetContent\(\)/);
  assert.match(editor, /onDraftChange: \(\(BSInstallCustomization\?\) -> Void\)\? = nil/);
  assert.match(editor, /Button\("Cancel"\) \{\s*onDraftChange\?\(nil\)\s*dismiss\(\)/);
  assert.match(editor, /\.onChange\(of: customization\) \{[^}]*onDraftChange\?\(/);
});
