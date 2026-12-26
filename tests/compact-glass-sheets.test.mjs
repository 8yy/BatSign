import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
const read = path => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');

test('imported options use measured compact height with accessible expansion', () => {
  const source = read('BatSign/Views/Common/BSPendingSignViews.swift');
  const sheet = source.slice(source.indexOf('private struct BSImportedAppChoiceSheet: View'));
  assert.match(sheet, /bsFittedSheetContent\(\)/);
  assert.match(sheet, /bsFittedSheet\(\)/);
  assert.doesNotMatch(sheet, /Text\("Make it yours"\)|Text\("These choices apply to this imported app only\."\)/);
  assert.match(sheet, /BSInstallOptionsSummary\(/);
  assert.match(sheet, /Button\("Not Now"/);
});

test('Proceed is a simple text action with its signing guard intact', () => {
  const source = read('BatSign/Views/Common/BSPendingSignViews.swift');
  const sheet = source.slice(source.indexOf('private struct BSImportedAppChoiceSheet: View'));
  const action = sheet.slice(sheet.indexOf('Button {'), sheet.indexOf('Button("Not Now"'));
  assert.match(action, /Text\("Proceed"\)/);
  assert.match(action, /\.buttonStyle\(\.plain\)/);
  assert.match(action, /\.font\(\.body\.weight\(\.medium\)\)/);
  assert.match(action, /minHeight: BS\.controlHeight/);
  assert.match(action, /\.disabled\(!customization\.isValid\)/);
  assert.match(action, /proceed\(customization\)/);
  assert.doesNotMatch(action, /BSPrimaryButtonStyle|gradient|shadow|Capsule/);
});

test('successful imports do not show an alert over the options sheet', () => {
  const source = read('BatSign/Backend/Observable/ExternalIPAImport.swift');
  const finish = source.slice(source.indexOf('private func finish('), source.indexOf('private func report('));
  assert.match(finish, /BSHaptics\.success\(\)/);
  assert.doesNotMatch(finish, /reportInstallOutcome\(/);
});

test('glass treatment respects reduced transparency and avoids opaque screen backing', () => {
  const source = read('BatSign/Views/Common/BSDesign.swift');
  assert.match(source, /accessibilityReduceTransparency/);
  assert.match(source, /BSGlassSheetModifier/);
  assert.match(source, /bsIsSheet/);
  assert.match(source, /dynamicTypeSize\.isAccessibilitySize/);
  assert.match(source, /presentationDetents/);
});
