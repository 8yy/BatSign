import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const source = (path) => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');

test('the install hostname resource is install.0xx.si', () => {
  assert.equal(source('BatSign/Resources/InstallTLS/commonName.txt').trim(), 'install.0xx.si');
});

test('TLS startup rejects stale identities instead of copying shared bundle credentials', () => {
  const tls = source('BatSign/Backend/Server/ServerInstaller+TLS.swift');
  assert.match(tls, /InstallTLSConfiguration\.identityDirectory/);
  assert.doesNotMatch(tls, /copyItem|Bundle\.main\.url/);
  assert.match(tls, /addresses\.allSatisfy/);
  assert.match(source('BatSign/Backend/Server/ServerInstaller.swift'), /URLSession\.shared\.data/);
});

test('the old TLS certificate and private key are excluded from app target membership', () => {
  const project = source('BatSign.xcodeproj/project.pbxproj');
  const membership = project.slice(project.indexOf('membershipExceptions = ('), project.indexOf('target = 3379C1B8'));
  assert.match(membership, /Resources\/InstallTLS\/server\.pem/);
  assert.match(membership, /Resources\/InstallTLS\/server\.crt/);
});
