import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const read = path => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');

test('cold sharing remains a document handoff, not a separate share-extension target', () => {
  const info = read('BatSign/Resources/Info.plist');
  const scene = read('BatSign/SceneDelegate.swift');
  assert.match(info, /<string>app\.batsign\.ios\.ipa<\/string>/);
  assert.match(info, /<string>com\.apple\.itunes\.ipa<\/string>/);
  assert.match(scene, /connectionOptions\.urlContexts/);
  assert.match(scene, /sceneDidBecomeActive/);
});
