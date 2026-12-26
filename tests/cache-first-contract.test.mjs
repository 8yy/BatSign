import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const read = p => readFileSync(new URL(`../${p}`, import.meta.url), 'utf8');
test('index builds loaded snapshots without awaiting network and subscriptions fetch independently', () => {
 const apps = read('BatSign/Views/Apps/BSAppsView.swift');
 const build = apps.split('private func _buildIndex(progressive: Bool = false) async {')[1].split('/// Typing')[0];
 assert.doesNotMatch(build, /await _viewModel\.fetchSources/);
 const sourceTask = apps.split('.task(id: _catalogSources) {')[1].split('.onChange(of: _refreshingSourceCount)')[0];
 assert.match(sourceTask, /await _viewModel\.fetchSources\(_catalogSources, refresh: true\)/, 'entry revalidates all visible feeds even while cached rows remain visible');
 assert.doesNotMatch(sourceTask, /_index\s*=\s*\[\]|_displayed\s*=\s*\[\]|removeAll\(/, 'forced refresh must not clear the visible catalog');
 assert.match(apps, /private func _refreshCatalog\(_ sources: \[AltSource\]\) async \{\s*_refreshContinues = !\(await _viewModel\.refreshSources\(sources\)\)/);
 const refresh = read('BatSign/Views/Sources/SourcesViewModel.swift').split('func refreshSources(')[1].split('func retrySource(')[0];
 assert.match(refresh, /await self\.fetchSources\(requested, refresh: true\)/, 'pull-to-refresh and retries also force revalidation');
 assert.match(apps, /var _catalogSources: \[AltSource\] \{\s*_sourceVisibility\.visibleSources\(_sources\)/);
 assert.match(build, /let sources = _catalogSources/);
 assert.match(apps, /\.refreshable \{\s*await _refreshCatalog\(_catalogSources\)/);
 assert.match(apps, /await _refreshCatalog\(failed\)/);
 assert.match(apps, /snapshot\.accepts\(generation: _indexGeneration, query: _effectiveQuery\)/);
 assert.match(apps, /BSAppIndex\.matchingOffsets\(blobs, query: trimmed\)/);
 assert.doesNotMatch(apps, /BSAppIndex\.filter\(index, query: trimmed\)/);
});
test('shared fetch callers recheck freshness, source detail observes revisions, Today refresh is forced', () => {
 const vm = read('BatSign/Views/Sources/SourcesViewModel.swift');
 assert.doesNotMatch(vm, /if !refresh, requested\.allSatisfy/);
 assert.match(vm, /struct FeedAccess/);
 assert.match(read('BatSign/Views/Sources/Apps/SourceAppsView.swift'), /\.onChange\(of: _indexKey\)/);
 assert.match(read('BatSign/Views/Discover/DiscoverView.swift'), /\.refreshable \{ await viewModel.fetchSources\(_sources, refresh: true\) \}/);
});
