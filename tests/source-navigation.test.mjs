import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const read = path => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');

// Source contracts supplement the device navigation check; they do not simulate SwiftUI.
test('Manage Sources reuses Settings navigation while standalone Sources owns its stack', () => {
  const settings = read('BatSign/Views/Settings/Sources/SourcePreferencesView.swift');
  const sources = read('BatSign/Views/Sources/BSSourcesView.swift');
  assert.match(settings, /NavigationLink\("Manage Sources"\)\s*\{\s*BSSourcesView\(embedded: true\)/);
  assert.match(sources, /var embedded: Bool = false/);
  assert.match(sources, /if embedded\s*\{\s*_content\s*\}\s*else\s*\{\s*NavigationStack\s*\{\s*_content/);
  assert.match(sources, /private var _content: some View/);
  assert.match(read('BatSign/Views/TabView/TabEnum.swift'), /case \.sources: BSSourcesView\(\)/);
});

test('source fetch lifecycle is keyed by subscriptions rather than published repository contents', () => {
  const sources = read('BatSign/Views/Sources/BSSourcesView.swift');
  assert.match(sources, /\.task\(id: Array\(_sources\)\)/);
  assert.doesNotMatch(sources, /\.task\(id:.*(?:hashValue|repositoryRevisions|_viewModel\.sources)/);
});
