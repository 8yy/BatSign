import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const read = path => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');

test('startup onboards instead of deleting official source', () => {
  const app = read('BatSign/BatSignApp.swift');
  assert.match(app, /Storage\.shared\.onboardBuiltInSources\(\)/);
  assert.doesNotMatch(app, /_removeBundledSource/);
});
test('Hub and startup use one inventory and URL-aware added status', () => {
  const hub = read('BatSign/Views/Sources/SourcesHubView.swift');
  assert.match(hub, /BuiltInSourceCatalog\.definitions/);
  assert.match(hub, /_storedURLKeys/);
  assert.doesNotMatch(hub, /private let _definitions: \[SourceDefinition\] = \[/);
});
test('onboarding keeps opt-outs separate from explicit adds and uses shared cached fetching', () => {
  const storage = read('BatSign/Backend/Storage/Storage+Sources.swift');
  assert.match(storage, /func onboardBuiltInSources\(/);
  assert.match(storage, /BuiltInSourceCatalog\.missingSources/);
  assert.match(storage, /SourcesViewModel\.shared\.fetchSources/);
  assert.match(storage, /BuiltInSourceCatalog\.setOptedOut\(true/);
  assert.match(storage, /BuiltInSourceCatalog\.setOptedOut\(false/);
  assert.match(storage, /_sourceURLExistsOnContextQueue/);
});
