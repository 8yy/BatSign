import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
const read = path => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');

test('imported packages use the source-app summary and focused editors directly', () => {
  const source = read('BatSign/Views/Common/BSPendingSignViews.swift');
  const sheet = source.slice(source.indexOf('private struct BSImportedAppChoiceSheet: View'));
  assert.match(sheet, /BSInstallOptionsSummary\(/);
  assert.match(sheet, /BSInstallCustomizationView\(\s*field: field,\s*initialCustomization: draft\.focusedCustomization \?\? customization,\s*onDraftChange: \{ draft\.updateFocusedCustomization\(\$0\) \}\s*\) \{ updated in/,
    'Focused editors must resume unconfirmed edits and report draft changes without changing the shared editor');
  assert.match(sheet, /draft\.customization = updated[\s\S]*draft\.focusedCustomization = nil[\s\S]*draft\.editingField = nil/,
    'Only confirmed editor updates replace the imported options and finish the focused edit');
  assert.match(sheet, /\.sheet\(item: \$editingField\)/);
  assert.match(sheet, /\.navigationTitle\("Install Options"\)/);
  assert.match(sheet, /\.bsFittedSheet\(\)/);
  assert.match(sheet, /\.bsFittedSheetContent\(\)/);
  assert.doesNotMatch(sheet, /Edit Signing Options|requestSigningEdit|SigningView\(/);
});

test('Proceed sends exact imported record and options without consuming a refused choice', () => {
  const source = read('BatSign/Views/Common/BSPendingSignViews.swift');
  assert.match(source, /proceed: \{ customization in/);
  assert.match(source, /uuid: imported\.uuid \?\? ""[\s\S]*?force: true,[\s\S]*?options: customization\.signingOptions,[\s\S]*?iconData: customization\.iconData/);
  assert.match(source, /guard accepted else \{ return false \}/);
  assert.match(source, /return true/);
  assert.match(source, /if !proceed\(customization\)/);
  assert.match(source, /BatSign\.importCustomization\./);
  assert.match(source, /JSONEncoder\(\)\.encode\(updated\)/);
});
