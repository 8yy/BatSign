import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

const root = new URL('../', import.meta.url);
const source = readFileSync(new URL('BatSign/Backend/Observable/UpdateManager.swift', root), 'utf8');

test('extracted production update lifecycle: gated requests, bounds, joins and cancellation', () => {
 const temp = mkdtempSync(join(tmpdir(), 'batsign-update-refresh-'));
 try {
  // Compile actual production lifecycle + reconciliation + fetch bridges. Only
  // candidate/storage matching is replaced here; separately exercised by policy tests.
  let lifecycle = source.slice(source.indexOf('@MainActor\nfinal class UpdateManager'), source.indexOf('\n\t// MARK: - Skips & Holds'));
  lifecycle = lifecycle.replace(/@Published /g, '').replace('final class UpdateManager: ObservableObject', 'final class UpdateManager')
   .replaceAll('URLSessionDataTask', 'GatedRequest');
  const policy = source.split('// BEGIN PURE UPDATE CANDIDATE POLICY')[1].split('// END PURE UPDATE CANDIDATE POLICY')[0];
  let seam = readFileSync(new URL('./update-refresh-lifecycle.swift', import.meta.url), 'utf8')
   .replace('REFRESH_CALL', '_ = await manager.refreshForUpdates(sources: sources, localApps: apps, waitNanoseconds: 30_000_000)');
  const file = join(temp, 'runtime.swift'), binary = join(temp, 'runtime');
  writeFileSync(file, 'import Foundation\nimport CoreData\n' + policy + '\n' + lifecycle + '\n' + seam);
  const build = spawnSync('swiftc', ['-parse-as-library', '-strict-concurrency=complete', '-warnings-as-errors', file, '-o', binary], { encoding: 'utf8', timeout: 60000 });
  assert.equal(build.status, 0, build.stderr);
  for (const scenario of ['bounded', 'join', 'cancel-gesture', 'cancel-owner', 'cancel-joiner', 'failure', 'delete-cancel', 'delete-app-cancel', 'window', 'empty']) {
   const run = spawnSync(binary, [scenario], { encoding: 'utf8', timeout: 10000 });
   assert.equal(run.status, 0, `${scenario}: ${run.stdout}\n${run.stderr}`);
   assert.match(run.stdout, /PASS:/);
  }
 } finally { rmSync(temp, { recursive: true, force: true }); }
});

test('actual production candidate scan preserves matching, provenance and cancellation', () => {
 const temp = mkdtempSync(join(tmpdir(), 'batsign-update-matching-'));
 try {
  const policy = source.split('// BEGIN PURE UPDATE CANDIDATE POLICY')[1].split('// END PURE UPDATE CANDIDATE POLICY')[0];
  const methods = source.slice(source.indexOf('\n\tprivate func _findUpdates('), source.indexOf('\n}\n\nprivate struct SourceMetadataCandidate'));
  const candidate = source.slice(source.indexOf('private struct SourceMetadataCandidate'));
  const publication = source.slice(source.indexOf('\n\tprivate func _publishCandidates('), source.indexOf('\n\t/// Independent feeds'));
  const seam = readFileSync(new URL('./update-refresh-matching.swift', import.meta.url), 'utf8')
   .replace('PRODUCTION_POLICY', policy).replace('PRODUCTION_METHODS', methods).replace('PRODUCTION_PUBLICATION', publication);
  const file = join(temp, 'runtime.swift'), binary = join(temp, 'runtime');
  writeFileSync(file, seam + '\n' + candidate);
  const build = spawnSync('swiftc', ['-parse-as-library', '-strict-concurrency=complete', '-warnings-as-errors', file, '-o', binary], { encoding: 'utf8', timeout: 60000 });
  assert.equal(build.status, 0, build.stderr);
  const run = spawnSync(binary, [], { encoding: 'utf8', timeout: 10000 });
  assert.equal(run.status, 0, run.stderr);
  assert.match(run.stdout, /PASS:/);
 } finally { rmSync(temp, { recursive: true, force: true }); }
});

test('Activity keeps existing rows/actions and binds real update-check state', () => {
 const library = readFileSync(new URL('BatSign/Views/Library/LibraryView.swift', root), 'utf8');
 assert.match(library, /\.refreshable \{ await _checkForUpdates\(\) \}/);
 assert.match(library, /await updateManager\.refreshForUpdates\(/);
 assert.match(library, /if updateManager\.isChecking/);
 assert.match(library, /Checking for updates/);
 assert.match(library, /updateManager\.failedSourceCount/);
 assert.match(library, /_signedApps\.map[\s\S]*\+ _importedApps\.map/);
 assert.match(library, /sources: Array\(_sources\)/);
 assert.match(library, /_activitySection\s+_activityLibrarySection/);
 assert.match(library, /DownloadItemView\(download: download/);
 assert.match(library, /LibraryActionPill\(/);
 assert.match(source, /await _findUpdates\(/);
 assert.match(source, /await Task\.yield\(\)/);
});
