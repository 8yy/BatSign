import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

test('activity percentages tolerate nonfinite and out-of-range measurements', () => {
  const directory = mkdtempSync(join(tmpdir(), 'batsign-live-progress-'));
  try {
    const text = readFileSync(new URL('../Shared/DownloadActivityAttributes.swift', import.meta.url), 'utf8');
    const model = text.slice(text.indexOf('struct DownloadActivityAttributes:'), text.indexOf('// MARK: - The mark'));
    const fixture = `import Foundation
protocol ActivityAttributes {}
${model}
@main struct Tests {
 static func main() {
  var state = DownloadActivityAttributes.ContentState(phase: .downloading, appName: "Test", progress: 0, detail: "", queued: 0)
  for (value, expected) in [(Double.nan, "0%"), (.infinity, "0%"), (-Double.infinity, "0%"), (-1, "0%"), (2, "100%"), (0.42, "42%")] {
   state.progress = value
   precondition(state.percentText == expected)
   precondition(state.compactText == expected)
   precondition(state.clampedProgress.isFinite)
  }
  state.phase = .signing
  precondition(!state.hasFraction && state.compactText == "SIGN")
  state.phase = .finished
  precondition(!state.phase.isActive && state.percentText == "100%")
  print("PASS: finite progress, overflow protection, unknown and terminal presentation")
 }
}`;
    const file = join(directory, 'progress.swift'), binary = join(directory, 'progress');
    writeFileSync(file, fixture);
    const build = spawnSync('swiftc', ['-parse-as-library', file, '-o', binary], { encoding: 'utf8', timeout: 60000 });
    assert.equal(build.status, 0, build.stderr);
    const run = spawnSync(binary, [], { encoding: 'utf8', timeout: 15000 });
    assert.equal(run.status, 0, run.stdout + run.stderr);
    console.log(run.stdout.trim());
  } finally { rmSync(directory, { recursive: true, force: true }); }
});
