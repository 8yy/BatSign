import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');

test('device signing preserves the Live Activity and requires its provisioning profile', () => {
  const sign = read('scripts/resign.sh');
  assert.doesNotMatch(sign, /rm -rf "\$APP\/PlugIns\/BatSignLiveActivity\.appex"/);
  assert.match(sign, /LIVE_ACTIVITY_PROFILE/);
  assert.match(sign, /validate-extension-profile\.py/);
  assert.match(sign, /sign --entitlements "\$WORK\/extension-entitlements.plist" "\$EXTENSION"/);
});

test('sprite canvas uses a fixed grid and pauses terminal or stale artwork', () => {
  const widget = read('BatSignLiveActivity/BatSignActivityBundle.swift');
  assert.match(widget, /frames\.flatMap/);
  assert.match(widget, /frames\.map\(\\\.count\)\.max/);
  assert.match(widget, /let isActive: Bool/);
  assert.match(widget, /paused: !isActive \|\| reduceMotion \|\| frames.count < 2/);
  assert.match(widget, /isActive: state.phase.isActive && !stale/);
});

test('progress labels and bars share finite clamped progress', () => {
  const model = read('Shared/DownloadActivityAttributes.swift');
  assert.doesNotMatch(model, /Int\(\(progress \* 100\)/);
  assert.match(model, /guard progress.isFinite else/);
  assert.match(model, /clampedProgress \* 100/);
});
