import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const source = (path) => readFileSync(new URL(`../BatSign/${path}`, import.meta.url), 'utf8');

test('archive staging saves metadata location after the copy completes', () => {
  const archive = source('Utilities/Handlers/ArchiveHandler.swift');
  const move = archive.slice(archive.indexOf('func move()'), archive.indexOf('func archive()'));
  assert.doesNotMatch(move, /return try await Task\.detached/);
  assert.match(move, /copyItem[\s\S]*?\}\.value\s*_payloadUrl = payloadUrl\s*stagedBundle = movedAppURL/);
  assert.doesNotMatch(source('Backend/Server/ServerSelfTest.swift'), /showAlertWithOk/);
});

test('manual OTA validates before handing off to iOS', () => {
  const view = source('Views/Library/Install/InstallPreviewView.swift');
  assert.match(view, /let installURL = try await installer\.validatedOTAInstallURL\(/);
  assert.match(view, /UIApplication\.shared\.open\(installURL\)/);
  assert.doesNotMatch(view, /iTunesLink|pageEndpoint/);
});

test('automatic OTA validates before retaining the staged installer and opening the link', () => {
  const manager = source('Backend/Observable/AutoSignManager.swift');
  const handoff = manager.slice(manager.indexOf('private func _serverInstall('));
  assert.match(handoff, /let url = try await installer\.validatedOTAInstallURL\([\s\S]*?Self\._retainInstaller\(installer\)[\s\S]*?UIApplication\.shared\.open\(url\)/);
});

test('automatic OTA does not mask Worker validation errors or send them to the pairing fallback', () => {
  const manager = source('Backend/Observable/AutoSignManager.swift');
  assert.match(manager, /do \{\s*try await _serverInstall\(app\)\s*if let identifier/);
  assert.doesNotMatch(manager, /The OTA server is unavailable and no pairing file is installed/);
});

test('local HTTPS serves manifest and IPA; compatibility validates a public manifest without a trust profile', () => {
  const server = source('Backend/Server/ServerInstaller.swift');
  const tls = source('Backend/Server/ServerInstaller+TLS.swift');
  const compute = source('Backend/Server/ServerInstaller+Compute.swift');
  assert.match(server, /case manifestEndpoint\.path:[\s\S]*?body: \.init\(data: localManifest\)/);
  assert.match(server, /case payloadEndpoint\.path:[\s\S]*?streamFile/);
  assert.match(compute, /selfCheck\(\)[\s\S]*?PropertyListSerialization\.data/);
  assert.match(compute, /URLQueryItem\(name: "url", value: manifestEndpoint\.absoluteString\)/);
  assert.match(compute, /if installScheme == "http"[\s\S]*?WorkerManifest\.installURL/);
  assert.doesNotMatch(compute, /api\.palera\.in/);
  assert.doesNotMatch(tls, /LocalCertificate\.prepare|0\.0\.0\.0/);
  assert.match(tls, /addresses\.allSatisfy/);
  assert.match(tls, /tlsConfiguration = tls/);
  assert.doesNotMatch(source('Views/Library/Install/InstallPreviewView.swift'), /requiresTrustStep|LocalCertificateProfileServer/);
});
