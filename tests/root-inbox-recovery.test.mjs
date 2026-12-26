import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';

const source = readFileSync(new URL('../BatSign/BatSignApp.swift', import.meta.url), 'utf8');
const appearance = source.slice(source.indexOf('\t\t\t.onAppear {'), source.indexOf('\t\t\t.onChange(of: scenePhase)'));
const active = source.slice(source.indexOf('case .active:'), source.indexOf('case .background:'));
const backgroundStart = source.indexOf('case .background:');
const background = source.slice(backgroundStart, source.indexOf('default:', backgroundStart));
const recovery = source.match(/private func _recoverInboxImportsIfUnlocked\(\) \{([\s\S]*?)\n\t\}/)?.[1] ?? '';

test('initial root appearance recovers Inbox only after establishing the biometric lock', () => {
  assert.match(appearance, /_recoverInboxImportsIfUnlocked\(\)/,
    'RootView.onAppear must recover Inbox without relying on SceneDelegate');
  assert.match(appearance, /if _biometricLock \{\s*_isLocked = true\s*\}\s*_hasAppeared = true\s*_recoverInboxImportsIfUnlocked\(\)/,
    'Initial recovery must follow lock initialization, including the no-lock path');
});

test('every active root transition retries Inbox recovery, not background transitions', () => {
  assert.match(active, /_recoverInboxImportsIfUnlocked\(\)/,
    'SwiftUI scene activation must recover Inbox independently of SceneDelegate');
  assert.doesNotMatch(background, /_recoverInboxImportsIfUnlocked\(\)/);
  assert.match(background, /if _biometricLock \{\s*_isLocked = true\s*\}/,
    'Background biometric relocking must remain intact');
});

test('recovery waits for an appeared, active, unlocked root and uses existing importer admission', () => {
  assert.match(source, /@State private var _hasAppeared = false/);
  assert.ok(/guard _hasAppeared, !_isLocked, UIApplication\.shared\.applicationState == \.active else \{ return \}/.test(recovery),
    'Recovery must preserve appearance/lock guards while using UIKit activity for manually hosted roots');
  assert.match(recovery, /ExternalIPAImport\.shared\.recoverInboxImports\(\)/,
    'Reuse the importer recovery/admission deduplication rather than reimplementing it');
  assert.equal((recovery.match(/recoverInboxImports\(\)/g) ?? []).length, 1);
});

test('UIKit activation retries recovery when a manually hosted root has no active scene phase', () => {
  assert.ok(/\.onReceive\(NotificationCenter\.default\.publisher\(for: UIApplication\.didBecomeActiveNotification\)\) \{ _ in\s*_recoverInboxImportsIfUnlocked\(\)\s*\}/.test(source),
    'RootView must observe UIKit activation independently of the SwiftUI scene phase');
});

test('dismissing the biometric cover retries deferred recovery after unlocking', () => {
  assert.match(source, /\.fullScreenCover\(isPresented: \$_isLocked, onDismiss: _lockPresentationDidDismiss\) \{\s*WSLockView\(onUnlock: \{ _isLocked = false \}\)/,
    'Deferred imports must resume on cover dismissal, not while the lock is presented');
  const dismiss = source.match(/private func _lockPresentationDidDismiss\(\) \{([\s\S]*?)\n\t\}/)?.[1] ?? '';
  assert.match(dismiss, /guard !_isLocked else \{ return \}[\s\S]*_lockPresentationPending = false\s*_recoverInboxImportsIfUnlocked\(\)/,
    'Dismissal must reject a still-locked root and clear the presentation barrier before recovery');
  assert.match(recovery, /_updateImportPresentationReadiness\(\)[\s\S]*guard BSTabSelection\.shared\.isImportPresentationReady else \{ return \}[\s\S]*ExternalIPAImport\.shared\.recoverInboxImports\(\)/,
    'The dismissal wrapper must recompute readiness before admitting recovery');
});
