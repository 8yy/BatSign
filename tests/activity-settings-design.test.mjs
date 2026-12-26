import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = path => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');
const activity = read('BatSign/Views/Download/BSActivityView.swift');
const history = read('BatSign/Views/Settings/Activity/ActivityView.swift');
const settings = read('BatSign/Views/Settings/SettingsView.swift');

test('Activity hosts one light live-work surface and the real Signed/Imports Library', () => {
  const library = read('BatSign/Views/Library/LibraryView.swift');
  assert.match(activity, /LibraryView\(embeddedInActivity: true\)/);
  assert.doesNotMatch(activity, /ActivityView\(\)|Recent Activity/);
  assert.match(library, /if embeddedInActivity/);
  assert.match(library, /_activitySection/);
  assert.match(library, /_activitySection\s+_activityLibrarySection/);
  const downloads = library.split('private var _activitySection: some View {')[1].split('private var _activityLibrarySection:')[0];
  assert.match(downloads, /Text\("Downloads"\)/);
  assert.match(downloads, /DownloadItemView\(download: download, downloadManager: _downloadManager\)/);
  assert.doesNotMatch(downloads, /BSActivityTimeline|BSSignStripSlot|Install status/);
  const toolbar = library.split('.toolbar {')[1].split('.refreshable')[0];
  assert.match(toolbar, /if embeddedInActivity\s*\{\s*ToolbarItem\(placement: \.topBarLeading\)/);
  assert.match(toolbar, /Picker\("Activity filter", selection: \$_selectedActivityScope\)/);
  assert.match(toolbar, /ForEach\(Scope\.allCases, id: \\.self\)/);
  assert.match(toolbar, /\.pickerStyle\(\.menu\)/);
  assert.match(toolbar, /\.accessibilityIdentifier\("activity-filter"\)/);
  assert.match(toolbar, /ToolbarItem\(placement: \.topBarTrailing\)\s*\{\s*Button\s*\{\s*_showInstallStatus = true/);
  assert.match(toolbar, /\.accessibilityLabel\("Install status"\)/);
  assert.match(toolbar, /\.accessibilityIdentifier\("activity-install-status"\)/);
  const statusSheet = library.split('.sheet(isPresented: $_showInstallStatus) {')[1].split('.sheet(isPresented: $_isImportingPresenting)')[0];
  assert.match(statusSheet, /NavigationStack/);
  assert.match(statusSheet, /if _hasInstallInProgress \{ BSSignStripSlot\(\) \}/);
  assert.match(statusSheet, /if _recentInstallStatuses\.isEmpty/);
  assert.match(statusSheet, /"Installation is in progress\." : "No install requests yet\."/);
  assert.match(statusSheet, /BSActivityTimeline\(entries: _recentInstallStatuses\)/);
  assert.match(statusSheet, /\.navigationTitle\("Install Status"\)/);
  assert.match(statusSheet, /\.presentationDetents\(\[\.medium, \.large\]\)/);
  assert.match(library, /case \.installRequested, \.installUnconfirmed, \.installDeferred, \.installed, \.failed:\s*return true/);
  assert.match(library, /case \.checked, \.downloaded, \.updated, \.renewed:\s*return false/);
  assert.match(library, /\}\.prefix\(8\)/);
  assert.match(library, /_appSection\(title: "Imported"/);
  assert.match(library, /case imported/);
  assert.match(library, /case signed/);
});

test('history reuses lazy rows without a containing card or lost details', () => {
  assert.match(history, /struct BSActivityTimeline: View/);
  assert.match(history, /let entries: \[ActivityEntry\]/);
  assert.match(history, /ForEach\(entries\)/);
  assert.match(history, /LazyVStack/);
  assert.match(history, /Text\(verbatim: detail\)/);
  assert.match(history, /_accessibilityValue\(for: entry\)/);
  assert.doesNotMatch(history, /\.bsCard\(/);
});

test('Settings leads with Telegram and retains exactly ten destinations with native large-title hierarchy', () => {
  assert.match(settings, /\.navigationBarTitleDisplayMode\(\.large\)/);
  const root = settings.slice(settings.indexOf('var body: some View {', settings.indexOf('struct SettingsView: View')), settings.indexOf('// MARK: - Sections'));
  assert.match(root, /List\s*\{\s*_communityCard\(\)/);
  assert.match(root, /\.accessibilityIdentifier\("settings\.summary-card"\)/);
  assert.doesNotMatch(root, /Everything in its place|settings\.introduction/);
  const community = settings.split('private func _communityCard() -> some View {')[1].split('private func _general()')[0];
  assert.match(community, /Link\(destination: URL\(string: "https:\/\/t\.me\/batsigner"\)!\)/);
  assert.match(community, /Text\(\.localized\("Join BatSign Telegram channel"\)\)/);
  assert.match(community, /\.accessibilityHint\(\.localized\("Opens the BatSign Telegram channel"\)\)/);
  assert.match(community, /\.buttonStyle\(\.plain\)/);
  const requested = ['certificates', 'sources', 'installation', 'general', 'appearanceSetup', 'appUpdates', 'automation', 'storage', 'files', 'reset'];
  for (const route of requested) {
    assert.match(root, new RegExp(`NavigationLink\\(value: Route\\.${route}\\)`));
  }
  assert.equal((root.match(/NavigationLink\(value: Route\./g) || []).length, requested.length);
  assert.doesNotMatch(root, /_profile\(\)|_footer\(\)/);
  assert.equal((root.match(/_communityCard\(\)/g) || []).length, 1, 'Telegram card appears once, not as a repeated intro');
  assert.match(settings, /case \.files: Form \{ _files\(\) \}\.navigationTitle\("Files"\)/);
  assert.match(settings, /case \.appearanceSetup: Form \{ _appearance\(\); _islandSkin\(\) \}\.navigationTitle\("Appearance"\)/);
  assert.match(settings, /case \.appUpdates: BatSignUpdatesView\(\)\.navigationTitle\("Updates"\)/);
  assert.match(settings, /case \.reset: ResetView\(\)/);
  assert.match(root, /\.tint\(BS\.onSurface\)/);
});

test('Activity keeps one title, live downloads, and the real Signed/Imports Library below them', () => {
  assert.match(activity, /LibraryView\(embeddedInActivity: true\)/);
  const library = read('BatSign/Views/Library/LibraryView.swift');
  const activityLibrary = library.split('private var _activityLibrarySection: some View {')[1].split('private func _matches')[0];
  assert.doesNotMatch(activityLibrary, /BSChipPicker|Picker\(/, 'Activity filtering belongs in the toolbar, not a second inline picker');
  assert.match(activityLibrary, /if _activityShowSigned && !_filteredSigned\.isEmpty/);
  assert.match(activityLibrary, /if _activityShowImported && !_filteredImported\.isEmpty/);
  assert.match(activityLibrary, /if _activityHasNoAppsForFilter \{ _emptyCard\(\) \}/);
  assert.match(library, /private var _activityShowSigned: Bool \{\s*_selectedActivityScope == \.all \|\| _selectedActivityScope == \.signed/);
  assert.match(library, /private var _activityShowImported: Bool \{\s*_selectedActivityScope == \.all \|\| _selectedActivityScope == \.imported/);
  assert.match(library, /private func _searchBar\(\)[\s\S]*BSChipPicker\([\s\S]*selection: \$_selectedScope/, 'standalone Library retains its own scope picker');
  assert.match(library, /DownloadItemView\(download: download/);
  assert.match(library, /@State private var _selectedActivityScope: Scope = \.all/);
  assert.doesNotMatch(activity, /ActivityView\(\)/);
  assert.doesNotMatch(activity, /Recent Activity/);
  assert.match(library, /navigationTitle\(\.localized\(embeddedInActivity \? "Activity"/);
  assert.match(library, /enum Scope: CaseIterable/);
  assert.match(library, /case imported/);
  assert.match(library, /_appSection\(title: "Imported"/);
  assert.match(library, /LibraryActionPill\(/);
});

test('Apps revalidates every selected source and shows ongoing coverage after rows appear', () => { 
  const apps = read('BatSign/Views/Apps/BSAppsView.swift');
  assert.match(apps, /fetchSources\(_catalogSources, refresh: true\)/);
  assert.match(apps, /let loading = _refreshingSourceCount > 0/);
  assert.match(apps, /Text\("Loading more sources…"\)/);
  assert.match(apps, /searching \|\| updating \|\| loading \|\| !failed\.isEmpty/);
  assert.match(apps, /_catalogSources\.filter/);
});
