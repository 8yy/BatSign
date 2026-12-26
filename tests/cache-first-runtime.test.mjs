import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

test('actual Swift coordinator publishes cache before gated network', () => {
 const temp = mkdtempSync(join(tmpdir(), 'batsign-cache-first-'));
 try {
  const vm = readFileSync(new URL('../BatSign/Views/Sources/SourcesViewModel.swift', import.meta.url), 'utf8').replace(/^import (?:AltSourceKit|SwiftUI|NimbleJSON)\n/gm, '');
  const seam = readFileSync(new URL('./cache-first-runtime.swift', import.meta.url), 'utf8');
  const file = join(temp, 'runtime.swift'), binary = join(temp, 'runtime');
  const index = readFileSync(new URL('../BatSign/Views/Common/BSAppList.swift', import.meta.url), 'utf8');
  const search = index.slice(index.indexOf('struct BSSearchSnapshot:'), index.indexOf('// MARK: - Index'));
  writeFileSync(file, vm + '\n' + search + '\n' + seam);
  const build = spawnSync('swiftc', ['-parse-as-library', '-strict-concurrency=complete', '-warnings-as-errors', file, '-o', binary], { encoding: 'utf8', timeout: 60000 });
  assert.equal(build.status, 0, build.stderr);
  const run = spawnSync(binary, [], { encoding: 'utf8', timeout: 15000 });
  assert.equal(run.status, 0, run.stderr);
  assert.match(run.stdout, /PASS: progressive cache/);
  const independent = spawnSync(binary, ['new-url'], { encoding: 'utf8', timeout: 15000 });
  assert.equal(independent.status, 0, independent.stderr);
  assert.match(independent.stdout, /PASS: new cached URL/);
  const refresh = spawnSync(binary, ['refresh-wait'], { encoding: 'utf8', timeout: 15000 });
  assert.equal(refresh.status, 0, refresh.stdout + refresh.stderr);
  assert.match(refresh.stdout, /PASS: bounded interactive refresh wait/);
  for (const status of ['404', '410']) {
   const retirement = spawnSync(binary, ['retirement-join', status], { encoding: 'utf8', timeout: 15000 });
   assert.equal(retirement.status, 0, retirement.stderr);
   assert.match(retirement.stdout, /PASS: retirement join/);
  }
 } finally {
  // temp is the exact directory returned by mkdtempSync, never a computed parent.
  assert.ok(temp.startsWith(join(tmpdir(), 'batsign-cache-first-')));
  rmSync(temp, { recursive: true, force: true });
 }
});
