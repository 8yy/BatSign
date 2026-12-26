import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const source = readFileSync(new URL('../BatSign/Views/Download/BSActivityView.swift', import.meta.url), 'utf8');

test('Activity download row displays app artwork without changing transfer controls', () => {
  assert.match(source, /WSAppIcon\(url: download\.artworkURL/);
  assert.match(source, /download\.signingIconData/);
  assert.doesNotMatch(source, /presentation\.phase == \.processing \? "shippingbox" : "arrow.down.circle"/);
  assert.match(source, /resumeDownload\(download\)/);
  assert.match(source, /cancelDownload\(download\)/);
});

test('download progress uses a rounded measured track and honest unknown state', () => {
  assert.match(source, /struct BSActivityDownloadProgressStyle: ProgressViewStyle/);
  assert.match(source, /configuration\.fractionCompleted/);
  assert.match(source, /fraction\.isFinite/);
  assert.match(source, /min\(1, max\(0, fraction\)\)/);
  assert.match(source, /Capsule\(\)/);
  assert.match(source, /accessibilityReduceMotion/);
  assert.match(source, /\.progressViewStyle\(BSActivityDownloadProgressStyle\(\)\)/);
  assert.match(source, /ProgressView\(\)\s*\.controlSize\(\.small\)/);
});
