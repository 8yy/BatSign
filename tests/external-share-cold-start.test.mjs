import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';

const read = path => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');

test('cold and background document handoffs drain the Inbox through the BatSign importer', () => {
  const scene = read('BatSign/SceneDelegate.swift');
  const importer = read('BatSign/Backend/Observable/ExternalIPAImport.swift');
  const dispatcher = read('BatSign/BatSignURLDispatcher.swift');
  const info = read('BatSign/Resources/Info.plist');

  assert.match(scene, /connectionOptions\.urlContexts/);
  assert.match(scene, /scene\(_ scene: UIScene, openURLContexts/);
  assert.match(scene, /sceneDidBecomeActive/);
  assert.match(scene, /recoverInboxImports\(\)/);
  assert.match(importer, /func recoverInboxImports\(\)/);
  assert.match(importer, /Documents.*Inbox|inboxDirectory/);
  assert.match(importer, /for file in files \{ _ = receive\(file\) \}/);
  assert.match(dispatcher, /ExternalIPAImport\.shared\.receive\(url\)/);
  assert.match(info, /com\.apple\.itunes\.ipa/);
  assert.match(info, /public\.zip-archive/);
  assert.match(info, /public\.data/);
});

test('URL schemes are BatSign-owned only', () => {
  const info = read('BatSign/Resources/Info.plist');
  const dispatcher = read('BatSign/BatSignURLDispatcher.swift');
  const registered = info.match(/<key>CFBundleURLSchemes<\/key>\s*<array>([\s\S]*?)<\/array>/)[1];
  assert.deepEqual([...registered.matchAll(/<string>([^<]+)<\/string>/g)].map(m => m[1]), ['batsign', 'signos']);
  const schemeLine = dispatcher.match(/if url\.scheme == ([^\n]+)\{/)[1];
  assert.match(schemeLine, /"batsign"/);
  assert.match(schemeLine, /"signos"/);
  assert.equal((schemeLine.match(/"/g) || []).length, 4, 'dispatcher accepts exactly the two registered schemes');
});
