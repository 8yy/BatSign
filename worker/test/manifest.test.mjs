import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import test from 'node:test';
import worker from '../src/index.mjs';

const fixture = {
  bundleid: 'app.batsign.fixture',
  name: `Test & <"App"> '📱'`,
  version: '1.2.3',
  fetchurl: 'https://127.0.0.1:4321/123e4567-e89b-12d3-a456-426614174000.ipa',
};

function request(params = fixture, path = '/genPlist', method = 'GET') {
  return new Request(`https://worker.example${path}?${new URLSearchParams(params)}`, { method });
}

test('emits a noncached plist with exactly the requested metadata and local IPA asset', async (t) => {
  t.mock.method(globalThis, 'fetch', () => { throw new Error('Unexpected network request'); });
  const response = await worker.fetch(request());
  assert.equal(response.status, 200);
  assert.match(response.headers.get('content-type'), /^application\/xml\b/);
  assert.equal(response.headers.get('cache-control'), 'no-store');
  const xml = await response.text();
  assert.match(xml, /Test &amp; &lt;&quot;App&quot;&gt; &apos;📱&apos;/u);
  const manifest = JSON.parse(execFileSync('python3', ['-c',
    'import json, plistlib, sys; print(json.dumps(plistlib.loads(sys.stdin.buffer.read())))',
  ], { input: xml, encoding: 'utf8' }));
  assert.deepEqual(manifest, { items: [{
    assets: [{ kind: 'software-package', url: fixture.fetchurl }],
    metadata: { 'bundle-identifier': fixture.bundleid, 'bundle-version': fixture.version,
      kind: 'software', title: fixture.name },
  }] });
  assert.equal(globalThis.fetch.mock.callCount(), 0);
});

test('rejects unknown routes and non-GET methods without caching errors', async () => {
  const notFound = await worker.fetch(request(fixture, '/other'));
  assert.equal(notFound.status, 404);
  assert.equal(notFound.headers.get('cache-control'), 'no-store');
  const methodError = await worker.fetch(request(fixture, '/genPlist', 'POST'));
  assert.equal(methodError.status, 405);
  assert.equal(methodError.headers.get('allow'), 'GET');
  assert.equal(methodError.headers.get('cache-control'), 'no-store');
});

const { bundleid: _omitted, ...missingBundleID } = fixture;
const invalid = [
  ['missing key', missingBundleID],
  ['duplicate key', [...Object.entries(fixture), ['name', 'another']]],
  ['extra key', { ...fixture, extra: 'unexpected-metadata' }],
  ['invalid bundle ID', { ...fixture, bundleid: 'app/batsign' }],
  ['overlong bundle ID', { ...fixture, bundleid: 'a'.repeat(256) }],
  ['blank name', { ...fixture, name: ' ' }],
  ['overlong name', { ...fixture, name: 'a'.repeat(257) }],
  ['illegal XML character', { ...fixture, name: 'bad\u0000name' }],
  ['blank version', { ...fixture, version: '' }],
  ['overlong version', { ...fixture, version: 'a'.repeat(65) }],
  ['overlong request URL', { ...fixture, name: '📱'.repeat(400) }],
];

const payload = fixture.fetchurl;
for (const [label, fetchurl] of Object.entries({
  'wrong hostname': payload.replace('127.0.0.1', '192.168.1.1'),
  credentials: payload.replace('127.0.0.1', 'user:pass@127.0.0.1'),
  'missing port': payload.replace(':4321', ''),
  'invalid port': payload.replace(':4321', ':65536'),
  'wrong path': payload.replace('/123e4567', '/other/123e4567'),
  query: `${payload}?extra=1`,
  fragment: `${payload}#extra`,
  'trailing newline': `${payload}\n`,
})) invalid.push([label, { ...fixture, fetchurl }]);

for (const [label, params] of invalid) {
  test(`rejects ${label}`, async () => {
    const response = await worker.fetch(request(params));
    assert.equal(response.status, 400);
    assert.equal(response.headers.get('cache-control'), 'no-store');
    assert.equal(await response.text(), 'Invalid manifest request.');
  });
}
