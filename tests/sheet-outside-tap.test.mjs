import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';
import test from 'node:test';

const source = readFileSync(new URL('../BatSign/Views/Common/BSDesign.swift', import.meta.url), 'utf8');
const helperStart = source.indexOf('private enum BSSheetOutsideTapPolicy');
const helperEnd = source.indexOf('private struct BSSheetContentHeightKey');
const apiStart = source.indexOf('\tfunc bsLiquidGlassSheet(');
const apiEnd = source.indexOf('\n\tfunc bsFittedSheet(', apiStart);

function run(command, args) {
  const result = spawnSync(command, args, { encoding: 'utf8', timeout: 60000 });
  assert.equal(result.status, 0, `${command} failed:\n${result.stdout}\n${result.stderr}`);
  return result.stdout.trim();
}

function withTemporaryDirectory(body) {
  const directory = mkdtempSync(join(tmpdir(), 'batsign-sheet-outside-'));
  try { body(directory); } finally { rmSync(directory, { recursive: true, force: true }); }
}

test('shared sheet API installs the lifecycle bridge for default and explicit outside actions', () => {
  assert.match(source, /func bsLiquidGlassSheet\(onOutsideTap: \(\(\) -> Void\)\? = nil\)/);
  assert.match(source, /BSGlassSheetModifier\(onOutsideTap: onOutsideTap\)/);
  assert.match(source, /BSOutsideTapSheetBridge\(onOutsideTap: onOutsideTap, dismiss: \{ dismiss\(\) \}\)/);
  assert.ok(helperStart >= 0, 'outside-tap policy and bridge must exist');
});

test('extracted production geometry and dismissal policy execute against Foundation', () => {
  assert.ok(helperStart >= 0, 'outside-tap policy must exist before extracting it');
  const policyEnd = source.indexOf('private struct BSOutsideTapSheetBridge', helperStart);
  assert.ok(policyEnd > helperStart);
  const policy = source.slice(helperStart, policyEnd);
  const fixture = `import Foundation
import CoreGraphics
${policy}
let frame = CGRect(x: 80, y: 200, width: 240, height: 400)
let bounds = CGRect(x: 0, y: 0, width: 400, height: 800)
func outside(_ x: CGFloat, _ y: CGFloat, frame: CGRect = frame) -> Bool {
    BSSheetOutsideTapPolicy.isOutside(CGPoint(x: x, y: y), presentedFrame: frame, containerBounds: bounds)
}
precondition(outside(200, 100), "phone dimming area")
precondition(outside(40, 300), "iPad leading margin")
precondition(outside(360, 300), "iPad trailing margin")
precondition(outside(200, 700), "iPad bottom margin")
precondition(!outside(200, 300), "sheet controls must not dismiss")
precondition(!outside(80, 200), "sheet origin is inside")
precondition(!outside(-1, 100), "outside container must not dismiss")
precondition(!outside(200, 900), "outside container must not dismiss")
precondition(!outside(20, 20, frame: .zero), "unlaid-out sheet must not dismiss")
precondition(!outside(20, 20, frame: bounds), "full-screen sheet has no outside area")
precondition(BSSheetOutsideTapPolicy.allowsDefaultDismissal(isModalInPresentation: false, delegateAllowsDismissal: nil))
precondition(BSSheetOutsideTapPolicy.allowsDefaultDismissal(isModalInPresentation: false, delegateAllowsDismissal: true))
precondition(!BSSheetOutsideTapPolicy.allowsDefaultDismissal(isModalInPresentation: false, delegateAllowsDismissal: false))
precondition(!BSSheetOutsideTapPolicy.allowsDefaultDismissal(isModalInPresentation: true, delegateAllowsDismissal: nil))
precondition(!BSSheetOutsideTapPolicy.allowsDefaultDismissal(isModalInPresentation: true, delegateAllowsDismissal: true))
print("15 geometry/dismissal checks passed")
`;
  withTemporaryDirectory(directory => {
    const file = join(directory, 'main.swift');
    const binary = join(directory, 'policy-tests');
    writeFileSync(file, fixture);
    run('xcrun', ['swiftc', file, '-o', binary]);
    assert.equal(run(binary, []), '15 geometry/dismissal checks passed');
  });
});

test('bridge and unchanged glass/fitted modifiers typecheck against the real UIKit simulator SDK', () => {
  assert.ok(helperStart >= 0 && helperEnd > helperStart, 'outside-tap bridge must exist');
  const start = source.indexOf('private struct BSSheetEnvironmentKey');
  const end = source.indexOf('// MARK: - Ground', start);
  assert.ok(start >= 0 && end > helperEnd);
  const sdk = run('xcrun', ['--sdk', 'iphonesimulator', '--show-sdk-path']);
  withTemporaryDirectory(directory => {
    const file = join(directory, 'SheetBridge.swift');
    writeFileSync(file, `import SwiftUI\nimport UIKit\nprivate enum BSStore { static let ground = Color.clear }\n${source.slice(start, end)}\nextension View {\n${source.slice(apiStart, apiEnd)}\n}\n`);
    run('xcrun', ['swiftc', '-typecheck', '-sdk', sdk, '-target', 'arm64-apple-ios16.0-simulator', file]);
  });
});

test('bridge owns only its recognizer and honors teardown, overlays, and explicit callback policy', () => {
  assert.ok(helperStart >= 0, 'outside-tap bridge must exist');
  const bridge = source.slice(helperStart, helperEnd);
  assert.match(bridge, /presentation\.presentedViewController === controller/, 'attachment must select the actual presented controller, not a child forwarding presentingViewController');
  assert.match(bridge, /container\.addGestureRecognizer\(outsideTap\)/);
  assert.match(bridge, /outsideTap\.view\?\.removeGestureRecognizer\(outsideTap\)/);
  assert.match(bridge, /dismantleUIViewController/);
  assert.match(bridge, /override func viewDidAppear/);
  assert.match(bridge, /override func viewDidLayoutSubviews/);
  assert.match(bridge, /override func viewWillDisappear/);
  assert.match(bridge, /cancelsTouchesInView = false/);
  assert.match(bridge, /hasOverlay/);
  assert.match(bridge, /children\.contains/);
  const action = bridge.slice(bridge.indexOf('@objc private func handleOutsideTap'));
  const custom = action.indexOf('if let onOutsideTap');
  const policy = action.indexOf('allowsDefaultDismissal');
  assert.ok(custom >= 0 && policy > custom, 'explicit callback must run before default dismissal restrictions');
  assert.match(action, /presentationControllerShouldDismiss\?\(presentation\)/);
  assert.doesNotMatch(bridge, /(?:presentation|presentationController)\.delegate\s*=|\.dismiss\(animated:|UIApplication|UIWindow|Timer|asyncAfter|DispatchQueue|dimmingView/);
});
