import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

test('production source loader obeys shared budget and durable cache generations', () => {
 const temp = mkdtempSync(join(tmpdir(), 'batsign-source-cache-'));
 try {
  const hub = readFileSync(new URL('../BatSign/Views/Sources/SourcesHubView.swift', import.meta.url), 'utf8');
  // Compile the production actor; only the unavailable app logging call is stripped.
  const loader = hub.slice(hub.indexOf('actor SourceFeedLoader {'), hub.indexOf('/// Uses the same Nuke'))
   .replace(/^.*Logger\.misc\.error\(.*$/gm, '');
  const policy = readFileSync(new URL('../BatSign/Views/Sources/RepositoryRefreshPolicy.swift', import.meta.url), 'utf8');
  const seam = readFileSync(new URL('./source-cache-runtime.swift', import.meta.url), 'utf8');
  const file = join(temp, 'runtime.swift'), binary = join(temp, 'runtime');
  writeFileSync(file, 'import Foundation\nimport CryptoKit\n' + loader + '\n' + policy + '\n' + seam);
  const build = spawnSync('swiftc', ['-parse-as-library', '-strict-concurrency=complete', '-warnings-as-errors', file, '-o', binary], { encoding: 'utf8', timeout: 60000 });
  assert.equal(build.status, 0, build.stderr);
  for (const scenario of ['clear', 'decode-clear', 'migration-clear', 'retire', 'budget', 'duplicate', 'migration', 'size', 'failure', 'unchanged', 'not-modified', 'validator-clear', 'validator-retire', 'not-modified-missing', 'disk-unchanged', 'offline-disabled', 'validator-inflight-clear', 'validator-inflight-retire', 'body-budget']) {
   const run = spawnSync(binary, [scenario], { encoding: 'utf8', timeout: 15000 });
   assert.equal(run.status, 0, `${scenario}: ${run.stderr}`);
   assert.match(run.stdout, /PASS:/);
  }
 } finally { rmSync(temp, { recursive: true, force: true }); }
});
