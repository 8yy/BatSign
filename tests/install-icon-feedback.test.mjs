import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
const read = path => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');

test('icon editor shows selected artwork and explicit loading feedback', () => {
  const source = read('BatSign/Views/Sources/Apps/Detail/InstallCustomization.swift');
  assert.match(source, /BSInstallIconPreview\(data: customization\.iconData, size: 64\)/);
  assert.match(source, /Text\("Image loaded"\)/);
  assert.match(source, /isLoadingIcon/);
  assert.match(source, /\.disabled\(isLoadingIcon\)/);
  assert.match(source, /\.task\(id: photo\)/);
  assert.match(source, /guard !Task\.isCancelled/);
});

test('source and imported summaries share a saved custom-icon thumbnail', () => {
  const source = read('BatSign/Views/Common/BSStore.swift');
  const summary = source.slice(source.indexOf('struct BSInstallOptionsSummary: View'), source.indexOf('// MARK: - Storefront install truth'));
  assert.match(summary, /if field == \.icon, customization\.iconData != nil/);
  assert.match(summary, /BSInstallIconPreview\(data: customization\.iconData, size: 28\)/);
  assert.match(summary, /install-options-icon-preview/);
});
