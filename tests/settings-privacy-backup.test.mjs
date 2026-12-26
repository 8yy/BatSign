import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const read=p=>readFileSync(new URL('../'+p,import.meta.url),'utf8');
test('App Lock checks authentication before enabling and badge changes reach consumer',()=>{
 const s=read('BatSign/Views/Settings/SettingsView.swift');
 assert.match(s,/context\.canEvaluatePolicy\(\.deviceOwnerAuthentication, error: &error\)/);
 assert.match(s,/guard context\.canEvaluatePolicy[\s\S]*?return\s*\}\s*_biometricLock = true/);
 assert.match(s,/onChange\(of: _badgeUpdates\).*updateBadgeFromState\(\)/);
});
test('backup never imports a foreign positional certificate selection',()=>{
 const s=read('BatSign/Views/Settings/Backup/BackupRestoreView.swift');
 assert.match(s,/managedKeys: Self\._managedKeys\)/);
 assert.doesNotMatch(s,/selectedCert/);
 assert.doesNotMatch(s,/replacingOccurrences\(of: "%lld"/);
 assert.match(s,/let restoredCount = payload\.settings\.count/);
});
