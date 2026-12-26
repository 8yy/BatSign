import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
const source = readFileSync(new URL('../BatSign/Views/Common/BSPendingSignViews.swift', import.meta.url), 'utf8');

test('import sheet outside tap uses the same durable Not Now action', () => {
  assert.match(source, /notNow: \{ deferImportChoice\(imported\) \}/);
  assert.match(source, /bsLiquidGlassSheet\(onOutsideTap: \{ deferImportChoice\(imported\) \}\)/);
  const method = source.slice(source.indexOf('private func deferImportChoice('), source.indexOf('private func presentNext('));
  assert.match(method, /guard selection\.isImportPresentationReady/);
  assert.match(method, /guard selection\.consumeImportChoice/);
  assert.match(method, /choiceRemovalFailed = true/);
  assert.match(method, /app = nil/);
  assert.doesNotMatch(method, /enqueueImported|removeItem/);
});

test('outside tap of focused editor cancels unsaved changes without closing import choices', () => {
  const sheet = source.slice(source.indexOf('private struct BSImportedAppChoiceSheet: View'));
  assert.match(sheet, /bsLiquidGlassSheet\(onOutsideTap: \{\s*draft\.updateFocusedCustomization\(nil\)\s*editingField = nil/);
});
