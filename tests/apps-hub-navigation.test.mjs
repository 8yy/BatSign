import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

const read = path => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');
const tabs = read('BatSign/Views/TabView/TabEnum.swift');
const hub = read('BatSign/Views/Apps/BSAppsHubView.swift');
const library = read('BatSign/Views/Library/LibraryView.swift');

test('explicit Library requests navigate while deferred import choices persist without switching any tab or hub section', () => {
  assert.match(tabs, /enum BSAppsHubDestination:/, 'hub needs one shared destination type');
  const destination = tabs.slice(tabs.indexOf('enum BSAppsHubDestination:'), tabs.indexOf('/// Shared selection'));
  const coordinator = tabs.slice(tabs.indexOf('@MainActor\nfinal class BSTabSelection'))
    .replaceAll('UserDefaults.standard', 'testDefaults');
  assert.match(coordinator, /init\(defaults: UserDefaults, importChoiceFileURL: URL\)/,
    'The extraction must retain the production injectable initializer');
  const temp = mkdtempSync(join(tmpdir(), 'batsign-hub-navigation-'));
  try {
    const file = join(temp, 'navigation.swift');
    const binary = join(temp, 'navigation');
    writeFileSync(file, `import Foundation
protocol ObservableObject {}
@propertyWrapper struct Published<Value> {
 var wrappedValue: Value
 init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
}
enum TabEnum: String {
 case activity, apps, settings
 static func migrating(_ raw: String) -> TabEnum { TabEnum(rawValue: raw) ?? .apps }
}
// Exercise the unchanged coordinator with isolated defaults and atomic queue storage.
let testDefaults = UserDefaults(suiteName: ProcessInfo.processInfo.environment["BATSIGN_TEST_DEFAULTS_SUITE"]!)!
let queueURL = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("import-choices.json")
${destination}
${coordinator}
@main struct NavigationTests {
 @MainActor static func main() {
  let suite = ProcessInfo.processInfo.environment["BATSIGN_TEST_DEFAULTS_SUITE"]!
  if CommandLine.arguments.contains("restore") {
   defer { testDefaults.removePersistentDomain(forName: suite) }
   let selection = BSTabSelection(defaults: testDefaults, importChoiceFileURL: queueURL)
   precondition(selection.pendingImportChoiceIDs == ["second-import"], "cold launch lost the unconsumed exact import ID")
   precondition(selection.consumeImportChoice("second-import"), "cold-restored choice removal failed")
   precondition(BSTabSelection(defaults: testDefaults, importChoiceFileURL: queueURL).pendingImportChoiceIDs == [], "consumption did not persist an empty queue")
   return
  }
  testDefaults.removePersistentDomain(forName: suite)
  testDefaults.set(["restored-import"], forKey: "BatSign.pendingImportChoiceIDs")
  let selection = BSTabSelection(defaults: testDefaults, importChoiceFileURL: queueURL)
  precondition(selection.pendingImportChoiceIDs == ["restored-import"], "launch did not restore pending imports")
  selection.consumeImportChoice("restored-import")
  for tab in [TabEnum.activity, .settings, .apps] { 
   for section in BSAppsHubDestination.allCases {
    selection.selection = tab
    selection.appsDestination = section
    let request = selection.libraryNavigationRequest
    let activityRequest = selection.activityLibraryRequest
    selection.requestImportChoice("")
    selection.requestImportChoice("first-import")
    selection.requestImportChoice("second-import")
    selection.requestImportChoice("first-import")
    precondition(selection.pendingImportChoiceIDs == ["first-import", "second-import"], "import IDs lost order, duplicated, or admitted a blank")
    precondition(BSTabSelection(defaults: testDefaults, importChoiceFileURL: queueURL).pendingImportChoiceIDs == selection.pendingImportChoiceIDs, "unmounted import choices are not durable")
    precondition(selection.selection == tab && selection.appsDestination == section, "staging or offering a choice navigated away from the current screen")
    precondition(selection.libraryNavigationRequest == request && selection.activityLibraryRequest == activityRequest, "a deferred choice issued a premature Library route")
    selection.consumeImportChoice("first-import")
    selection.consumeImportChoice("unknown-import")
    precondition(selection.pendingImportChoiceIDs == ["second-import"], "consumption removed another import")
    precondition(BSTabSelection(defaults: testDefaults, importChoiceFileURL: queueURL).pendingImportChoiceIDs == ["second-import"], "exact-ID consumption was not saved")
    selection.consumeImportChoice("second-import")
   }
  }
  for tab in [TabEnum.activity, .settings, .apps] {
   for section in BSAppsHubDestination.allCases {
    selection.selection = tab
    selection.appsDestination = section
    let request = selection.libraryNavigationRequest
    selection.openLibrary()
    precondition(selection.selection == .activity, "import did not select Activity tab")
    precondition(selection.appsDestination == .apps, "Activity-owned Library must not change Apps browsing")
    precondition(selection.libraryNavigationRequest != request, "repeated import cannot pop a stale detail path")
   }
  }
  selection.appsDestination = .apps
  selection.selection = .settings
  selection.selection = .apps
  precondition(selection.appsDestination == .apps, "ordinary tab switching reset the section")
  selection.requestSignedInstall("first")
  selection.requestSignedInstall("second")
  selection.requestSignedInstall("first")
  precondition(selection.pendingSignedInstallIDs == ["first", "second"], "unmounted Library lost or duplicated exact install requests")
  selection.consumeSignedInstall("first")
  precondition(selection.pendingSignedInstallIDs == ["second"], "consumption removed another signing result")
  selection.requestSignedInstall("")
  precondition(selection.pendingSignedInstallIDs == ["second"], "blank request was admitted")
  selection.requestImportChoice("second-import")
  print("PASS: explicit Library handoff, deferred durable exact-ID imports, repeat requests, retained tab selection")
 }
}
`);
    const build = spawnSync('swiftc', ['-parse-as-library', file, '-o', binary], { encoding: 'utf8', timeout: 60000 });
    assert.equal(build.status, 0, build.stderr);
    const env = { ...process.env, BATSIGN_TEST_DEFAULTS_SUITE: `app.batsign.navigation-test.${temp.split('/').pop()}` };
    const run = spawnSync(binary, [temp], { encoding: 'utf8', timeout: 15000, env });
    assert.equal(run.status, 0, run.stdout + run.stderr);
    const restored = spawnSync(binary, [temp, 'restore'], { encoding: 'utf8', timeout: 15000, env });
    assert.equal(restored.status, 0, restored.stdout + restored.stderr);
    console.log(run.stdout.trim());
  } finally {
    rmSync(temp, { recursive: true, force: true });
  }
});

test('Library request consumption pops once and preserves an ordinary detail/back return', () => {
  const start = hub.indexOf('private func applyLibraryNavigationRequest()');
  assert.ok(start >= 0, 'hub must reconcile pending requests on appearance');
  const end = hub.indexOf('\n    }', start) + '\n    }'.length;
  const method = hub.slice(start, end);
  const temp = mkdtempSync(join(tmpdir(), 'batsign-hub-request-'));
  try {
    const file = join(temp, 'request.swift'), binary = join(temp, 'request');
    writeFileSync(file, `import Foundation
struct NavigationPath { var count = 0 }
final class Selection { var libraryNavigationRequest = UUID() }
final class Hub {
 let tabSelection = Selection()
 var handledLibraryNavigationRequest: UUID?
 var navigationPath = NavigationPath()
 ${method}
 func check() {
  applyLibraryNavigationRequest()
  navigationPath.count = 1
  applyLibraryNavigationRequest()
  precondition(navigationPath.count == 1, "ordinary reappearance popped detail")
  tabSelection.libraryNavigationRequest = UUID()
  applyLibraryNavigationRequest()
  precondition(navigationPath.count == 0, "pending import left stale detail")
  navigationPath.count = 1
  applyLibraryNavigationRequest()
  precondition(navigationPath.count == 1, "consumed request replayed")
 }
}
Hub().check()
print("PASS: pending Library request consumed once; ordinary reappearance preserves path")
`);
    const build = spawnSync('swiftc', [file, '-o', binary], { encoding: 'utf8', timeout: 60000 });
    assert.equal(build.status, 0, build.stderr);
    const run = spawnSync(binary, [], { encoding: 'utf8', timeout: 15000 });
    assert.equal(run.status, 0, run.stdout + run.stderr);
    console.log(run.stdout.trim());
  } finally { rmSync(temp, { recursive: true, force: true }); }
});

test('external imports defer navigation and signing until the durable exact-ID choice is ready', () => {
  const importer = read('BatSign/Backend/Observable/ExternalIPAImport.swift');
  const core = read('BatSign/Utilities/BSCore.swift');
  const handler = read('BatSign/Utilities/Handlers/AppFileHandler.swift');
  const prompt = read('BatSign/Views/Common/BSPendingSignViews.swift');
  assert.doesNotMatch(importer, /BSTabSelection\.shared\.(?:openLibrary|requestSigningEdit)\(/, 'a shared import must not switch screens before a choice');
  assert.match(importer, /let delivery = try await Task\.detached[\s\S]*return try Self\.stage\(source\)[\s\S]*resume\(delivery\)/,
    'Only successfully staged, app-owned deliveries can reach the importer');
  assert.match(importer, /BSCore\.handlePackageFile\(archive, deferSigningForChoice: true, importID: delivery\.id\) \{ error in[\s\S]*if let error \{ throw error \}\s*try self\.complete\(delivery\)/,
    'The exact delivery ID must survive database import and only successful completion can offer a choice');
  assert.match(importer, /private func complete\(_ delivery: Delivery\) throws \{[\s\S]*guard try Storage\.shared\.committedImportedAppExists\(uuid: delivery\.id\.uuidString\) else[\s\S]*guard BSTabSelection\.shared\.requestImportChoice\(delivery\.id\.uuidString\) else \{\s*throw ExternalImportError\.choiceNotSaved\s*\}[\s\S]*Self\.discardInboxCopy\(for: delivery\)/,
    'Offer the exact committed record and persist its choice before retiring the owned input');
  assert.match(core, /importID: importID/);
  assert.match(core, /try await handler\.addToDatabase\(\)[\s\S]*await MainActor\.run \{\s*onImported\?\(handler\.importedAppID\)\s*completion\(nil\)/, 'offer the exact saved record, never a newest-row guess');
  assert.match(handler, /self\._uuid = \(importID \?\? UUID\(\)\)\.uuidString/);
  assert.match(handler, /var importedAppID: String \{ _uuid \}/);
  assert.match(handler, /try await _awaitImport\(bundle: bundle\)/);
  assert.match(handler, /if _deferSigningForChoice \{ return \}\s*if _signImmediately/, 'deferred imports cannot enter automatic signing first');
  assert.match(prompt, /\.task\(id: selection\.pendingImportChoiceIDs\)\s*\{\s*presentNext\(\)/, 'unmounted or relaunched choice UI observes the durable queue');
  assert.match(prompt, /let id = selection\.pendingImportChoiceIDs\.first/);
  assert.match(prompt, /request\.predicate = NSPredicate\(format: "uuid == %@", id\)/);
  assert.match(prompt, /BSInstallOptionsSummary\(/);
  assert.match(prompt, /BSInstallCustomizationView\(\s*field: field,\s*initialCustomization: draft\.focusedCustomization \?\? customization,\s*onDraftChange: \{ draft\.updateFocusedCustomization\(\$0\) \}/);
  assert.match(prompt, /if !acceptedChoiceIDs\.contains\(id\) \{[\s\S]*guard accepted else \{ return false \}\s*acceptedChoiceIDs\.insert\(id\)\s*\}\s*guard selection\.consumeImportChoice\(imported\.uuid \?\? ""\) else/,
    'Only admitted signing consumes the request; retrying failed removal must not enqueue twice');
  assert.match(prompt, /enqueueImported\(\s*uuid: imported\.uuid \?\? "",\s*reason: \.autoSign,\s*force: true/);
  assert.match(prompt, /notNow: \{ deferImportChoice\(imported\) \}/);
  assert.match(prompt, /private func deferImportChoice\(_ imported: Imported\) \{\s*guard selection\.isImportPresentationReady else \{ return \}\s*guard selection\.consumeImportChoice\(imported\.uuid \?\? ""\) else \{\s*choiceRemovalFailed = true\s*return\s*\}/,
    'Not Now must preserve the request and sheet when durable removal fails');
  assert.match(prompt, /\.interactiveDismissDisabled\(\)/, 'every offered choice needs an explicit durable resolution');
});

// These contracts protect SwiftUI wiring; they do not simulate device lifecycle or accessibility.
test('Apps keeps the catalog chrome light with Import as its only top action', () => {
  assert.match(hub, /@ObservedObject private var tabSelection = BSTabSelection\.shared/);
  assert.match(hub, /accessibilityLabel\("Import IPA"\)/);
  assert.match(hub, /\.foregroundStyle\(BS\.onSurface\)/);
  assert.doesNotMatch(hub, /Picker\("Section"/);
  assert.doesNotMatch(hub, /Apps sections/);
  assert.doesNotMatch(hub, /searchScopes/);
});

test('Import keeps the adaptive neutral toolbar color', () => {
  const tokens = read('BatSign/Views/Common/BSDesign.swift');
  assert.match(tokens, /static let onSurface = Color\.primary/);
  const toolbar = hub.slice(hub.indexOf('.toolbar {'), hub.indexOf('.sheet(isPresented:'));
  const label = toolbar.split('Image(systemName: "arrow.down")')[1].split('.accessibilityLabel(')[0];
  assert.match(label, /\.foregroundStyle\(BS\.onSurface\)/);
  assert.match(label, /\.frame\(width: BS\.controlHeight, height: BS\.controlHeight\)/);
  assert.equal((toolbar.match(/\.tint\(BS\.onSurface\)/g) ?? []).length, 1);
});

test('hub owns the embedded stack and Library keeps one explicitly local search field', () => {
  assert.match(library, /if embeddedInAppsHub \|\| embeddedInActivity\s*\{\s*_content\s*\}\s*else\s*\{\s*NavigationStack\s*\{\s*_content/);
  assert.match(library, /private var _content: some View/);
  assert.match(library, /placeholder: \.localized\("Search Library"\)/);
  assert.match(hub, /LibraryView\(embeddedInAppsHub: true/);
  assert.match(hub, /if tabSelection\.appsDestination == \.library\s*\{\s*content\s*\}\s*else\s*\{\s*content\.searchable/);
  assert.match(library, /navigationBarTitleDisplayMode\(embeddedInAppsHub \? \.inline : \.large\)/);
  assert.doesNotMatch(hub, /Back to Apps/);
});

test('detail/back keeps query and newest ordering; only explicit Library requests reset the hub path', () => {
  assert.match(hub, /@State private var query = ""/);
  assert.doesNotMatch(hub, /SortOption|Picker\("Sort"|Sort apps|arrow\.up\.arrow\.down/);
  assert.doesNotMatch(tabs, /case today = "Today"/);
  assert.doesNotMatch(hub, /case \.today:|DiscoverView\(/);
  assert.match(hub, /accessibilityLabel\("Import IPA"\)/);
  assert.match(hub, /NavigationStack\(path: \$navigationPath\)/);
  assert.match(hub, /\.onChange\(of: tabSelection\.libraryNavigationRequest\) \{ _ in\s*applyLibraryNavigationRequest\(\)/);
  assert.match(hub, /\.onAppear\s*\{\s*applyLibraryNavigationRequest\(\)/, 'consume requests made while the tab was inactive');
  assert.match(hub, /guard handledLibraryNavigationRequest != tabSelection\.libraryNavigationRequest else \{ return \}/, 'ordinary tab returns must preserve their detail path');
  assert.match(hub, /handledLibraryNavigationRequest = tabSelection\.libraryNavigationRequest\s*navigationPath = NavigationPath\(\)/);
  assert.match(hub, /\.navigationDestination\(for: BSAppItem\.self\)/);
  assert.doesNotMatch(hub, /query = ""[\s\S]*query = ""|\.id\(query\)|onDisappear/);
  assert.match(hub, /BSAppsView\(embeddedQuery: query, embeddedSort: "newest"\)/);
  assert.match(library, /if !_isCompletelyEmpty\s*\{/);
});
