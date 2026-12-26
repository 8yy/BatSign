import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

const read = path => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');
const source = read('BatSign/Backend/Observable/AutoSignManager.swift');
const policy = source.slice(source.indexOf('private func _certificate(for app:'), source.indexOf('// MARK: - Fetch helpers'));

test('explicitly cleared active BatSign certificate choice blocks arbitrary fallback', () => {
  const cleared = policy.indexOf('integer(forKey: "BatSign.selectedCert") < 0 { return nil }');
  assert.ok(cleared >= 0 && cleared < policy.indexOf('if let defaultCert'));
  assert.match(policy, /if UserDefaults\.standard\.object\(forKey: "BatSign\.selectedCert"\) != nil,/);
  assert.match(policy, /let selectedIndex = UserDefaults\.standard\.integer\(forKey: "BatSign\.selectedCert"\)/);
  assert.match(read('BatSign/Views/Settings/Certificates/CertificatesView.swift'), /@AppStorage\("BatSign\.selectedCert"\)/, 'automatic selection reads the same active preference as Settings');
});

test('certificate selection preserves healthy identities, cleared choices, and validated fallback order', () => {
  const temp = mkdtempSync(join(tmpdir(), 'batsign-auto-certificate-'));
  try {
    const file = join(temp, 'selection.swift'), binary = join(temp, 'selection');
    writeFileSync(file, `import Foundation
protocol AppInfoPresentable {}
struct App: AppInfoPresentable {}
struct Options {}
struct CertificatePair: Equatable {
 let id: String
 var revoked = false
 var expiration: Date? = nil
 var isDefault = false
}
final class Preferences {
 var values: [String: Int] = [:]
 func object(forKey key: String) -> Any? { values[key] }
 func integer(forKey key: String) -> Int { values[key] ?? 0 }
}
enum UserDefaults { static let standard = Preferences() }
final class Storage {
 static let shared = Storage()
 var existing: CertificatePair?
 var certificates: [CertificatePair] = []
 func getCertificate(from app: AppInfoPresentable) -> CertificatePair? { existing }
 func getAllCertificates() -> [CertificatePair] { certificates }
 func getCertificate(for index: Int) -> CertificatePair? {
  certificates.indices.contains(index) ? certificates[index] : nil
 }
}
final class Selector {
 ${policy}
 func choose() -> CertificatePair? { _certificate(for: App(), options: Options()) }
}
let selector = Selector()
let first = CertificatePair(id: "first")
let selected = CertificatePair(id: "selected", expiration: Date().addingTimeInterval(3600))
let preferred = CertificatePair(id: "default", isDefault: true)
let revoked = CertificatePair(id: "revoked", revoked: true, isDefault: true)
let expired = CertificatePair(id: "expired", expiration: Date().addingTimeInterval(-3600), isDefault: true)
Storage.shared.certificates = [first, selected, preferred]
UserDefaults.standard.values = ["BatSign.selectedCert": -1]
precondition(selector.choose() == nil, "cleared active choice fell through to default or legacy preference")
Storage.shared.existing = selected
precondition(selector.choose() == selected, "clearing fallback changed a healthy app's existing identity")
Storage.shared.existing = first
precondition(selector.choose() == first, "existing identity without expiration was not preserved")
for unhealthy in [revoked, expired] {
 Storage.shared.existing = unhealthy
 precondition(selector.choose() == nil, "unhealthy existing identity bypassed the cleared-choice guard")
}
Storage.shared.existing = nil
UserDefaults.standard.values = ["BatSign.selectedCert": 1]
precondition(selector.choose() == preferred, "healthy default lost its intended precedence")
Storage.shared.certificates = [first, selected]
precondition(selector.choose() == selected, "active selected index was ignored")
UserDefaults.standard.values = ["BatSign.selectedCert": 99]
precondition(selector.choose() == first, "out-of-range choice did not use healthy fallback")
Storage.shared.certificates = [revoked, expired, selected]
for index in [0, 1] {
 UserDefaults.standard.values = ["BatSign.selectedCert": index]
 precondition(selector.choose() == selected, "revoked/expired selected or default certificate was admitted")
}
Storage.shared.certificates = [revoked, expired]
precondition(selector.choose() == nil, "unhealthy-only store returned a certificate")
Storage.shared.certificates = []
precondition(selector.choose() == nil, "empty store returned a certificate")
print("PASS: active preference, preserved identities, healthy defaults, selected index and safe fallbacks")
`);
    const build = spawnSync('swiftc', [file, '-o', binary], { encoding: 'utf8', timeout: 60000 });
    assert.equal(build.status, 0, build.stderr);
    const run = spawnSync(binary, [], { encoding: 'utf8', timeout: 15000 });
    assert.equal(run.status, 0, run.stdout + run.stderr);
  } finally {
    rmSync(temp, { recursive: true, force: true });
  }
});
